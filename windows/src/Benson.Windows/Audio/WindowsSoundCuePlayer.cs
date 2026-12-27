using System.IO;
using Benson.Core.Abstractions;
using Benson.Core.Audio;
using Benson.Core.Models;
using Benson.Core.State;
using NAudio.Wave;
using ThreadingTimer = System.Threading.Timer;

namespace Benson.Windows.Audio;

/// <summary>
/// Full earcon catalog matching macOS <c>SoundCuePlayer.Cue</c>, including error, sleep,
/// session-closed, noted, and tick cues in addition to the core <see cref="SoundCue"/> set.
/// </summary>
public enum ExtendedSoundCue
{
    Wake,
    Listening,
    Done,
    Confirm,
    Abort,
    Noted,
    Sleep,
    Tick,
    /// <summary>Something failed and Benson stopped (bad key, provider error, mic unavailable).</summary>
    Error,
    /// <summary>The open-mic window closed on its own; the wake word is needed again.</summary>
    SessionClosed
}

/// <summary>
/// Tactile paper and wood cue player powered by
/// <see cref="WaveOutEvent"/>, automatically releasing the audio device after 1.5 s of idle time.
/// </summary>
public sealed class WindowsSoundCuePlayer : ISoundCuePlayer
{
    private const int IdleDisposeDelayMs = 1500;

    private readonly AppState _appState;
    private readonly object _lock = new();
    private readonly Dictionary<ExtendedSoundCue, byte[]> _wavCache = [];
    private WaveOutEvent? _output;
    private WaveFileReader? _reader;
    private MemoryStream? _stream;
    private ThreadingTimer? _idleTimer;
    private int _generation;
    private bool _disposed;

    public WindowsSoundCuePlayer(AppState appState)
    {
        _appState = appState ?? throw new ArgumentNullException(nameof(appState));
    }

    public void Play(SoundCue cue) => Play(MapCue(cue));

    public void PlayError() => Play(ExtendedSoundCue.Error);
    public void PlaySessionClosed() => Play(ExtendedSoundCue.SessionClosed);
    public void PlaySleep() => Play(ExtendedSoundCue.Sleep);
    public void PlayNoted() => Play(ExtendedSoundCue.Noted);
    public void PlayTick() => Play(ExtendedSoundCue.Tick);

    public void Play(ExtendedSoundCue cue)
    {
        if (!_appState.EnableChimes) return;

        byte[] wav;
        WaveOutEvent? oldOut;
        WaveFileReader? oldReader;
        MemoryStream? oldStream;
        int gen;

        lock (_lock)
        {
            if (_disposed) return;
            if (!_wavCache.TryGetValue(cue, out wav!))
            {
                wav = BuildWarmGlassWav(cue);
                _wavCache[cue] = wav;
            }

            _idleTimer?.Change(Timeout.Infinite, Timeout.Infinite);
            (oldOut, oldReader, oldStream) = DetachPlayerLocked();
            gen = ++_generation;
        }

        DisposeResources(oldOut, oldReader, oldStream);

        MemoryStream? ms = null;
        WaveFileReader? reader = null;
        WaveOutEvent? output = null;
        try
        {
            ms = new MemoryStream(wav, writable: false);
            reader = new WaveFileReader(ms);
            output = new WaveOutEvent { DesiredLatency = 60, NumberOfBuffers = 2 };
            output.Init(reader);

            int durationMs = Math.Clamp((int)reader.TotalTime.TotalMilliseconds, 40, 2000);
            int capturedGen = gen;
            lock (_lock)
            {
                if (_disposed || _generation != capturedGen)
                {
                    DisposeResources(output, reader, ms);
                    return;
                }
                _stream = ms;
                _reader = reader;
                _output = output;
                output.Play();

                _idleTimer ??= new ThreadingTimer(OnIdleTimer, null, Timeout.Infinite, Timeout.Infinite);
                _idleTimer.Change(durationMs + IdleDisposeDelayMs, Timeout.Infinite);
            }
        }
        catch
        {
            DisposeResources(output, reader, ms);
        }
    }

    private static ExtendedSoundCue MapCue(SoundCue cue) => cue switch
    {
        SoundCue.Wake => ExtendedSoundCue.Wake,
        SoundCue.Done => ExtendedSoundCue.Done,
        SoundCue.Confirm => ExtendedSoundCue.Confirm,
        SoundCue.Abort => ExtendedSoundCue.Abort,
        _ => Enum.TryParse<ExtendedSoundCue>(cue.ToString(), ignoreCase: true, out var ext)
            ? ext
            : ExtendedSoundCue.Wake
    };

    public static byte[] BuildWarmGlassWav(ExtendedSoundCue cue) => TactileSoundAssets.Wav(cue switch
    {
        ExtendedSoundCue.Wake => "wake",
        ExtendedSoundCue.Listening => "listening",
        ExtendedSoundCue.Done => "done",
        ExtendedSoundCue.Confirm => "confirm",
        ExtendedSoundCue.Abort or ExtendedSoundCue.Sleep => "abort",
        ExtendedSoundCue.Noted or ExtendedSoundCue.SessionClosed => "noted",
        ExtendedSoundCue.Tick => "tick",
        ExtendedSoundCue.Error => "error",
        _ => throw new ArgumentOutOfRangeException(nameof(cue))
    });

    private void OnIdleTimer(object? state)
    {
        WaveOutEvent? oldOut;
        WaveFileReader? oldReader;
        MemoryStream? oldStream;

        lock (_lock)
        {
            if (_output is null || _output.PlaybackState == PlaybackState.Playing)
                return;
            (oldOut, oldReader, oldStream) = DetachPlayerLocked();
        }

        DisposeResources(oldOut, oldReader, oldStream);
    }

    private (WaveOutEvent?, WaveFileReader?, MemoryStream?) DetachPlayerLocked()
    {
        var o = _output;
        var r = _reader;
        var s = _stream;
        _output = null;
        _reader = null;
        _stream = null;
        return (o, r, s);
    }

    private static void DisposeResources(WaveOutEvent? output, WaveFileReader? reader, MemoryStream? stream)
    {
        try { output?.Stop(); } catch { }
        try { output?.Dispose(); } catch { }
        try { reader?.Dispose(); } catch { }
        try { stream?.Dispose(); } catch { }
    }

    public void Dispose()
    {
        WaveOutEvent? oldOut;
        WaveFileReader? oldReader;
        MemoryStream? oldStream;
        ThreadingTimer? timer;

        lock (_lock)
        {
            if (_disposed) return;
            _disposed = true;
            _generation++;
            (oldOut, oldReader, oldStream) = DetachPlayerLocked();
            timer = _idleTimer;
            _idleTimer = null;
        }

        try { timer?.Dispose(); } catch { }
        DisposeResources(oldOut, oldReader, oldStream);
    }
}
