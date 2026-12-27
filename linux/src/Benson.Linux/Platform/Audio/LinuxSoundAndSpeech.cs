using System.Diagnostics;
using Benson.Core.Abstractions;
using Benson.Core.Audio;
using Benson.Core.Models;
using Benson.Core.State;
using Benson.Linux.Platform.Tools;
using Benson.Windows.Audio;

namespace Benson.Linux.Platform.Audio;

/// <summary>
/// The same tactile cues as the Mac and Windows apps, played
/// through libpulse-simple on a background thread.
/// </summary>
internal sealed class LinuxSoundCuePlayer : ISoundCuePlayer
{
    private readonly AppState? _state;
    private readonly Dictionary<SoundCue, short[]> _cache = new();
    private readonly object _lock = new();
    private int _generation;
    private bool _disposed;

    public LinuxSoundCuePlayer(AppState? state)
    {
        _state = state;
    }

    public void Play(SoundCue cue)
    {
        if (_disposed || _state is { EnableChimes: false }) return;
        short[] pcm;
        int gen;
        lock (_lock)
        {
            if (!_cache.TryGetValue(cue, out pcm!))
            {
                pcm = Synthesize(cue);
                _cache[cue] = pcm;
            }
            gen = ++_generation;
        }
        ThreadPool.UnsafeQueueUserWorkItem(_ =>
        {
            try { PulseSimple.PlayPcm16(pcm, 24_000, "Benson chime", () => _disposed || Volatile.Read(ref _generation) != gen); }
            catch { }
        }, null);
    }

    public static short[] Synthesize(SoundCue cue)
    {
        var wav = TactileSoundAssets.Wav(cue switch
        {
            SoundCue.Wake => "wake",
            SoundCue.Listening => "listening",
            SoundCue.Done => "done",
            SoundCue.Confirm => "confirm",
            SoundCue.Abort => "abort",
            SoundCue.SessionClosed => "noted",
            _ => throw new ArgumentOutOfRangeException(nameof(cue))
        });
        var pcm = new short[(wav.Length - 44) / 2];
        for (int i = 0; i < pcm.Length; i++)
            pcm[i] = System.Buffers.Binary.BinaryPrimitives.ReadInt16LittleEndian(wav.AsSpan(44 + i * 2, 2));
        return pcm;
    }

    public void Dispose()
    {
        _disposed = true;
        Interlocked.Increment(ref _generation);
    }
}

/// <summary>
/// Spoken replies with the voices that come with Benson (<see cref="ParadeeVoice"/>), or with the desktop's speech service:
/// speech-dispatcher (spd-say) when present, else espeak-ng. The microphone is muted while speaking so Benson never hears itself; only the part that listens for somebody
/// speaking over the reply hears it, together with what the computer plays (<see cref="PlayedSoundMonitor"/>).
/// </summary>
internal sealed class LinuxTtsPlayer : ITtsPlayer
{
    private static readonly string? SpdSay = new[] { "/usr/bin/spd-say", "/usr/local/bin/spd-say" }.FirstOrDefault(File.Exists);
    private static readonly string? Espeak = new[] { "/usr/bin/espeak-ng", "/usr/bin/espeak", "/usr/local/bin/espeak-ng" }.FirstOrDefault(File.Exists);

    private readonly object _lock = new();
    private Process? _current;
    /// <summary>One of Benson's own voices speaks, for the reply with this number.</summary>
    private int? _saying;
    private readonly ParadeeVoice _paradee;
    private Action<bool>? _setMicMuted;
    private int _generation;
    private bool _disposed;
    private readonly PlayedSoundMonitor _played;
    private const int LongestWaitAfterGivingWayMs = 20_000;

    /// <summary>How fast to speak, asked for each sentence.</summary>
    public Func<ReplyVoiceSpeed> Speed { get; set; } = () => ReplyVoiceSpeed.Normal;

    public LinuxTtsPlayer(Action<string>? log = null)
    {
        _paradee = new ParadeeVoice(log: log);
        _played = new PlayedSoundMonitor(() => Listener);
    }

    public IReplyListener? Listener { get; set; }

    /// <summary>The desktop has a speech service.</summary>
    public static bool HasSystemVoice => SpdSay is not null || Espeak is not null;

    /// <summary>What speaks, for the status list.</summary>
    public string Describe(DarianVoiceChoice voice) =>
        voice.IsParadee() && _paradee.IsInstalled ? voice.DisplayName()
        : SpdSay is not null ? "speech-dispatcher"
        : Espeak is not null ? "eSpeak NG"
        : _paradee.IsInstalled ? "Benson's own voices" : "Not installed (speech-dispatcher)";

    public bool IsSpeaking
    {
        get
        {
            lock (_lock) return _current is { HasExited: false } || _saying is not null;
        }
    }

    /// <summary>Darian voice binaries are Windows and Mac only; Benson's own voices are here too.</summary>
    public bool IsDarianBinaryAvailable(DarianVoiceChoice voice) => voice.IsParadee() && _paradee.IsInstalled;

    public void WarmUp(DarianVoiceChoice voice) => _paradee.WarmUp(voice);

    public void Speak(string text, DarianVoiceChoice voice, Action<bool>? setMicMuted = null)
    {
        if (_disposed || voice == DarianVoiceChoice.Off || string.IsNullOrWhiteSpace(text)) return;
        bool own = voice.IsParadee() && _paradee.IsInstalled;
        if (!own && !HasSystemVoice) return;
        string clean = text.Replace('\n', ' ').Trim();
        if (clean.Length > 1200) clean = clean[..1200];
        Stop();
        int gen;
        lock (_lock)
        {
            gen = ++_generation;
            _setMicMuted = setMicMuted;
        }

        _ = Task.Run(async () =>
        {
            if (own && await SayAsync(text, voice, setMicMuted, gen).ConfigureAwait(false)) return;
            if (!HasSystemVoice || Volatile.Read(ref _generation) != gen) return;
            var psi = new ProcessStartInfo { UseShellExecute = false, RedirectStandardError = true, RedirectStandardOutput = true };
            ProcessRunner.ScrubEnvironment(psi);
            if (SpdSay is not null)
            {
                psi.FileName = SpdSay;
                psi.ArgumentList.Add("-w");
                psi.ArgumentList.Add("-e");
                // From -100 to 100, where 0 is the pace the person chose for the computer.
                if (Speed() is var pace && pace != ReplyVoiceSpeed.Normal)
                {
                    psi.ArgumentList.Add("-r");
                    psi.ArgumentList.Add(pace == ReplyVoiceSpeed.Faster ? "15" : "-25");
                }
            }
            else
            {
                psi.FileName = Espeak!;
                psi.ArgumentList.Add("-s");
                psi.ArgumentList.Add(((int)MathF.Round(175 * Speed().Factor())).ToString(System.Globalization.CultureInfo.InvariantCulture));
                psi.ArgumentList.Add("--stdin");
            }
            Process? p = null;
            try
            {
                setMicMuted?.Invoke(true);
                if (await HearsItselfAsync().ConfigureAwait(false)) Listener?.Speaking(clean);
                psi.RedirectStandardInput = true;
                p = Process.Start(psi);
                if (p is null) return;
                lock (_lock)
                {
                    if (gen != _generation) { try { p.Kill(); } catch { } return; }
                    _current = p;
                }
                await p.StandardInput.WriteAsync(clean).ConfigureAwait(false);
                p.StandardInput.Close();
                await p.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(120)).ConfigureAwait(false);
            }
            catch
            {
            }
            finally
            {
                lock (_lock)
                {
                    if (ReferenceEquals(_current, p)) _current = null;
                }
                try { p?.Dispose(); } catch { }
                if (Volatile.Read(ref _generation) == gen) setMicMuted?.Invoke(false);
            }
        });
    }

    /// <summary>Without the played sound Benson cannot tell its own voice from the user's, and stays deaf until it is done.</summary>
    private async Task<bool> HearsItselfAsync()
    {
        if (Listener is null) return false;
        var opening = _played.UseAsync();
        await Task.WhenAny(opening, Task.Delay(1_000)).ConfigureAwait(false);
        return opening is { IsCompletedSuccessfully: true, Result: true };
    }

    /// <summary>
    /// Says the reply with one of Benson's own voices, sentence by sentence, the next one made while the last is still
    /// heard. False: the voice could not say the first one, and nothing was played.
    /// </summary>
    private async Task<bool> SayAsync(string text, DarianVoiceChoice voice, Action<bool>? setMicMuted, int gen)
    {
        var sentences = StreamingSentenceChunker.SpeakableSentences(text);
        if (sentences.Count == 0) return true;
        bool Cancelled() => _disposed || Volatile.Read(ref _generation) != gen;
        lock (_lock)
        {
            if (gen != _generation) return true;
            _saying = gen;
        }
        bool muted = false;
        try
        {
            var next = _paradee.SayAsync(sentences[0], voice, speed: Speed());
            for (int i = 0; i < sentences.Count && !Cancelled(); i++)
            {
                short[]? pcm = await next.ConfigureAwait(false);
                if (i + 1 < sentences.Count) next = _paradee.SayAsync(sentences[i + 1], voice, speed: Speed());
                if (Cancelled()) break;
                if (pcm is null)
                {
                    if (i == 0) return false;
                    continue;
                }
                if (!muted)
                {
                    muted = true;
                    setMicMuted?.Invoke(true);
                }
                if (await HearsItselfAsync().ConfigureAwait(false)) Listener?.Speaking(sentences[i]);
                if (!PulseSimple.PlayPcm16(pcm, ParadeeVoice.Rate, "Benson", Cancelled) && i == 0) return false;
            }
            return true;
        }
        catch (Exception e)
        {
            Debug.WriteLine(e);
            return true;
        }
        finally
        {
            lock (_lock)
            {
                if (_saying == gen) _saying = null;
            }
            if (muted && Volatile.Read(ref _generation) == gen) setMicMuted?.Invoke(false);
        }
    }

    public void Stop() => Stop(reopen: true);

    public void GiveWay()
    {
        Stop(reopen: false);
        // Whatever happens, Benson does not stay deaf.
        int gen = Volatile.Read(ref _generation);
        _ = Task.Delay(LongestWaitAfterGivingWayMs).ContinueWith(_ => { if (Volatile.Read(ref _generation) == gen) ReopenMicrophone(); }, TaskScheduler.Default);
    }

    public void ReopenMicrophone()
    {
        Action<bool>? unmute;
        lock (_lock)
        {
            _generation++;
            unmute = _setMicMuted;
        }
        unmute?.Invoke(false);
    }

    private void Stop(bool reopen)
    {
        Process? p;
        Action<bool>? unmute;
        bool wasSaying;
        lock (_lock)
        {
            p = _current;
            _current = null;
            wasSaying = _saying is not null;
            _saying = null;
            _generation++;
            unmute = _setMicMuted;
        }
        if (p is not null)
        {
            try { if (!p.HasExited) p.Kill(entireProcessTree: true); } catch { }
            if (SpdSay is not null)
            {
                var psi = new ProcessStartInfo(SpdSay, "-C") { UseShellExecute = false };
                ProcessRunner.ScrubEnvironment(psi);
                try { using var cancel = Process.Start(psi); } catch { }
            }
        }
        if (reopen && (p is not null || wasSaying)) unmute?.Invoke(false);
    }

    public void Dispose()
    {
        _played.Dispose();
        Stop();
        _disposed = true;
        _paradee.Dispose();
    }
}

/// <summary>Linux has no built-in system speech recognizer; Earlybird (bundled) and Parakeet cover local voice.</summary>
internal sealed class NoSystemSpeechEngine : IWindowsSpeechEngine
{
    public event Action<string, bool>? TranscriptReceived { add { } remove { } }
    public bool IsActive => false;
    public void Start() { }
    public void Stop() { }
    public void FeedAudio16k(ReadOnlySpan<short> pcm16k) { }
    public void ResetBuffer() { }
    public void Flush() { }
    public void Dispose() { }
}
