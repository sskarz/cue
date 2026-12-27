using System.Buffers.Binary;

namespace Benson.Core.Audio;

/// <summary>Shared a10 paper, pen and stamp recordings, 24 kHz mono PCM.</summary>
public static class TactileSoundAssets
{
    public static byte[] Wav(string name)
    {
        using var stream = typeof(TactileSoundAssets).Assembly.GetManifestResourceStream($"Benson.Sound.{name}.wav")
            ?? throw new InvalidOperationException($"Missing tactile sound asset: {name}");
        using var output = new MemoryStream();
        stream.CopyTo(output);
        byte[] wav = output.ToArray();
        // Keep the native players' established master gain.
        for (int i = 44; i + 1 < wav.Length; i += 2)
        {
            short sample = BinaryPrimitives.ReadInt16LittleEndian(wav.AsSpan(i, 2));
            BinaryPrimitives.WriteInt16LittleEndian(wav.AsSpan(i, 2), (short)Math.Round(sample * 0.24));
        }
        return wav;
    }
}
