using System.Buffers.Binary;

namespace Voicecribe.Core.Audio;

/// <summary>一段錄好的音訊（16-bit PCM 單聲道 WAV），交給語音轉文字伺服器。</summary>
public sealed class AudioPayload
{
    public AudioPayload(byte[] wavData, int sampleRate, double duration)
    {
        WavData = wavData;
        SampleRate = sampleRate;
        Duration = duration;
    }

    /// <summary>由 float 取樣（-1…1）建立 WAV 音訊。</summary>
    public AudioPayload(ReadOnlySpan<float> samples, int sampleRate)
    {
        WavData = WavEncoder.Encode(samples, sampleRate);
        SampleRate = sampleRate;
        Duration = sampleRate > 0 ? (double)samples.Length / sampleRate : 0;
    }

    public byte[] WavData { get; }
    public int SampleRate { get; }
    /// <summary>秒數。</summary>
    public double Duration { get; }
}

/// <summary>把 float 取樣編成 16-bit PCM 單聲道 WAV。</summary>
public static class WavEncoder
{
    public const int HeaderSize = 44;

    public static byte[] Encode(ReadOnlySpan<float> samples, int sampleRate)
    {
        const short channels = 1;
        const short bitsPerSample = 16;
        const short blockAlign = channels * bitsPerSample / 8;
        int dataSize = samples.Length * blockAlign;
        var data = new byte[HeaderSize + dataSize];
        var span = data.AsSpan();

        "RIFF"u8.CopyTo(span);
        BinaryPrimitives.WriteInt32LittleEndian(span[4..], 36 + dataSize);
        "WAVE"u8.CopyTo(span[8..]);
        "fmt "u8.CopyTo(span[12..]);
        BinaryPrimitives.WriteInt32LittleEndian(span[16..], 16);          // fmt chunk size
        BinaryPrimitives.WriteInt16LittleEndian(span[20..], 1);           // PCM
        BinaryPrimitives.WriteInt16LittleEndian(span[22..], channels);
        BinaryPrimitives.WriteInt32LittleEndian(span[24..], sampleRate);
        BinaryPrimitives.WriteInt32LittleEndian(span[28..], sampleRate * blockAlign);
        BinaryPrimitives.WriteInt16LittleEndian(span[32..], blockAlign);
        BinaryPrimitives.WriteInt16LittleEndian(span[34..], bitsPerSample);
        "data"u8.CopyTo(span[36..]);
        BinaryPrimitives.WriteInt32LittleEndian(span[40..], dataSize);

        int offset = HeaderSize;
        foreach (float sample in samples)
        {
            float clamped = float.IsFinite(sample) ? Math.Clamp(sample, -1f, 1f) : 0f;
            BinaryPrimitives.WriteInt16LittleEndian(span[offset..], (short)MathF.Round(clamped * short.MaxValue));
            offset += 2;
        }
        return data;
    }

    /// <summary>一段取樣的 RMS 音量（0…1）。</summary>
    public static float Rms(ReadOnlySpan<float> samples)
    {
        if (samples.IsEmpty) return 0;
        double sum = 0;
        foreach (float s in samples) sum += s * s;
        return (float)Math.Sqrt(sum / samples.Length);
    }

    /// <summary>把 RMS 換成 0…1 的顯示音量（約 -50 dB 到 0 dB），給波形用。</summary>
    public static float DisplayLevel(float rms)
    {
        if (rms <= 0) return 0;
        double db = 20 * Math.Log10(rms);
        return (float)Math.Clamp((db + 50) / 50, 0, 1);
    }
}

/// <summary>產生互動聲音用的短提示音（WAV）。</summary>
public static class ToneGenerator
{
    /// <param name="frequencies">依序播放的頻率（Hz）。</param>
    /// <param name="noteSeconds">每個音的長度。</param>
    public static byte[] Chime(IReadOnlyList<double> frequencies, double noteSeconds = 0.07, int sampleRate = 44100, float volume = 0.25f)
    {
        int perNote = (int)(noteSeconds * sampleRate);
        var samples = new float[perNote * frequencies.Count];
        for (int n = 0; n < frequencies.Count; n++)
        {
            for (int i = 0; i < perNote; i++)
            {
                double t = (double)i / sampleRate;
                // 短的淡入淡出，避免爆音
                double envelope = Math.Min(1, Math.Min(i, perNote - i) / (0.008 * sampleRate));
                samples[n * perNote + i] = (float)(Math.Sin(2 * Math.PI * frequencies[n] * t) * envelope * volume);
            }
        }
        return WavEncoder.Encode(samples, sampleRate);
    }

    /// <summary>開始錄音：由低到高。</summary>
    public static byte[] Start() => Chime([660, 990]);

    /// <summary>結束錄音：由高到低。</summary>
    public static byte[] Stop() => Chime([990, 660]);
}
