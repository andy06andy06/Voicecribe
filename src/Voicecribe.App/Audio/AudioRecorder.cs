using NAudio.CoreAudioApi;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Voicecribe.Core.Audio;

namespace Voicecribe.App.Audio;

/// <summary>用 WASAPI 錄音，結束時轉成 16 kHz 單聲道。</summary>
public sealed class AudioRecorder : IDisposable
{
    public const int TargetSampleRate = 16_000;
    private static readonly Guid IeeeFloatSubtype = new("00000003-0000-0010-8000-00aa00389b71");

    private readonly object _lock = new();
    private WasapiCapture? _capture;
    private MMDevice? _device;
    private List<float> _samples = [];
    private int _sourceRate;
    private TaskCompletionSource? _stopped;
    private Exception? _error;

    /// <summary>即時音量（0–1，已換算成顯示用的大小）。在錄音執行緒上觸發。</summary>
    public event Action<float>? LevelChanged;

    /// <summary>錄音中途發生錯誤（例如裝置被拔掉）。在錄音執行緒上觸發。</summary>
    public event Action<Exception>? Failed;

    public bool IsRecording => _capture is not null;

    /// <summary>開始錄音。找不到麥克風時丟出 <see cref="InvalidOperationException"/>。</summary>
    public void Start(string? deviceId)
    {
        if (_capture is not null) return;

        _device = AudioDevices.Resolve(deviceId) ?? throw new InvalidOperationException("找不到麥克風。請確認麥克風已連接。");
        var capture = new WasapiCapture(_device, useEventSync: true, audioBufferMillisecondsLength: 50);
        _sourceRate = capture.WaveFormat.SampleRate;
        lock (_lock) _samples = new List<float>(_sourceRate * 30);
        _error = null;
        _stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

        capture.DataAvailable += OnData;
        capture.RecordingStopped += (_, e) =>
        {
            if (e.Exception is not null)
            {
                _error = e.Exception;
                Failed?.Invoke(e.Exception);
            }
            _stopped?.TrySetResult();
        };

        _capture = capture;
        try
        {
            capture.StartRecording();
        }
        catch
        {
            Cleanup();
            throw;
        }
    }

    /// <summary>停止錄音，回傳 16 kHz 單聲道音訊。</summary>
    public async Task<AudioPayload> StopAsync()
    {
        var capture = _capture;
        if (capture is null) return new AudioPayload(ReadOnlySpan<float>.Empty, TargetSampleRate);

        try
        {
            capture.StopRecording();
            if (_stopped is { } stopped)
                await Task.WhenAny(stopped.Task, Task.Delay(1000)).ConfigureAwait(false);
        }
        finally
        {
            Cleanup();
        }

        float[] samples;
        lock (_lock) samples = _samples.ToArray();
        var resampled = Resample(samples, _sourceRate, TargetSampleRate);
        return new AudioPayload(resampled, TargetSampleRate);
    }

    /// <summary>直接丟掉錄音。</summary>
    public void Abort()
    {
        if (_capture is null) return;
        try { _capture.StopRecording(); } catch { }
        Cleanup();
    }

    public void Dispose() => Abort();

    private void Cleanup()
    {
        if (_capture is { } capture)
        {
            capture.DataAvailable -= OnData;
            capture.Dispose();
        }
        _capture = null;
        _device?.Dispose();
        _device = null;
    }

    private void OnData(object? sender, WaveInEventArgs e)
    {
        if (sender is not WasapiCapture capture || e.BytesRecorded <= 0) return;
        var mono = ToMono(e.Buffer, e.BytesRecorded, capture.WaveFormat);
        if (mono.Length == 0) return;
        lock (_lock) _samples.AddRange(mono);
        LevelChanged?.Invoke(WavEncoder.DisplayLevel(WavEncoder.Rms(mono)));
    }

    /// <summary>把 WASAPI 的原始資料（float 或 PCM，多聲道）轉成單聲道 float。</summary>
    internal static float[] ToMono(byte[] buffer, int bytes, WaveFormat format)
    {
        int channels = Math.Max(1, format.Channels);
        int bits = format.BitsPerSample;
        bool isFloat = format.Encoding == WaveFormatEncoding.IeeeFloat
            || (format is WaveFormatExtensible ext && ext.SubFormat == IeeeFloatSubtype);
        int bytesPerSample = bits / 8;
        if (bytesPerSample == 0) return [];
        int frames = bytes / (bytesPerSample * channels);
        var result = new float[frames];

        for (int f = 0; f < frames; f++)
        {
            float sum = 0;
            for (int c = 0; c < channels; c++)
            {
                int offset = (f * channels + c) * bytesPerSample;
                sum += ReadSample(buffer, offset, bits, isFloat);
            }
            result[f] = sum / channels;
        }
        return result;
    }

    private static float ReadSample(byte[] buffer, int offset, int bits, bool isFloat)
    {
        if (isFloat)
        {
            return bits == 64
                ? (float)BitConverter.ToDouble(buffer, offset)
                : BitConverter.ToSingle(buffer, offset);
        }
        return bits switch
        {
            16 => BitConverter.ToInt16(buffer, offset) / 32768f,
            24 => ((buffer[offset] << 8) | (buffer[offset + 1] << 16) | (buffer[offset + 2] << 24)) / 2147483648f,
            32 => BitConverter.ToInt32(buffer, offset) / 2147483648f,
            8 => (buffer[offset] - 128) / 128f,
            _ => 0,
        };
    }

    internal static float[] Resample(float[] samples, int sourceRate, int targetRate)
    {
        if (samples.Length == 0 || sourceRate == targetRate || sourceRate <= 0) return samples;

        var source = new ArraySampleProvider(samples, sourceRate);
        var resampler = new WdlResamplingSampleProvider(source, targetRate);
        var output = new List<float>((int)((long)samples.Length * targetRate / sourceRate) + 1024);
        var buffer = new float[8192];
        int read;
        while ((read = resampler.Read(buffer, 0, buffer.Length)) > 0)
        {
            for (int i = 0; i < read; i++) output.Add(buffer[i]);
        }
        return output.ToArray();
    }

    private sealed class ArraySampleProvider(float[] samples, int sampleRate) : ISampleProvider
    {
        private int _position;

        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(sampleRate, 1);

        public int Read(float[] buffer, int offset, int count)
        {
            int n = Math.Min(count, samples.Length - _position);
            if (n <= 0) return 0;
            Array.Copy(samples, _position, buffer, offset, n);
            _position += n;
            return n;
        }
    }
}
