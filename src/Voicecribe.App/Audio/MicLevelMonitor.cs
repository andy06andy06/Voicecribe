using System.Windows.Threading;
using NAudio.CoreAudioApi;
using NAudio.Wave;
using Voicecribe.Core.Audio;

namespace Voicecribe.App.Audio;

/// <summary>只量音量、不保存聲音的輕量收音，給麥克風選單的音量條用。</summary>
public sealed class MicLevelMonitor : IDisposable
{
    private readonly Dispatcher _dispatcher;
    private WasapiCapture? _capture;
    private MMDevice? _device;
    private float _level;

    /// <summary>目前顯示的音量（0–1）。在 UI 執行緒上觸發。</summary>
    public event Action<float>? LevelChanged;

    public MicLevelMonitor(Dispatcher dispatcher) => _dispatcher = dispatcher;

    /// <summary>目前在收音的裝置 ID；null 表示沒有在收音。</summary>
    public string? DeviceId { get; private set; }

    /// <summary>開始量指定麥克風（null 是系統預設）。打不開時回傳 false。</summary>
    public bool Start(string? deviceId)
    {
        Stop();
        try
        {
            _device = AudioDevices.Resolve(deviceId);
            if (_device is null) return false;
            var capture = new WasapiCapture(_device, useEventSync: true, audioBufferMillisecondsLength: 50);
            capture.DataAvailable += OnData;
            _capture = capture;
            DeviceId = _device.ID;
            capture.StartRecording();
            return true;
        }
        catch
        {
            Stop();
            return false;
        }
    }

    public void Stop()
    {
        if (_capture is { } capture)
        {
            capture.DataAvailable -= OnData;
            try { capture.StopRecording(); } catch { }
            capture.Dispose();
        }
        _capture = null;
        _device?.Dispose();
        _device = null;
        DeviceId = null;
        _level = 0;
    }

    public void Dispose() => Stop();

    private void OnData(object? sender, WaveInEventArgs e)
    {
        if (sender is not WasapiCapture capture || e.BytesRecorded <= 0) return;
        var mono = AudioRecorder.ToMono(e.Buffer, e.BytesRecorded, capture.WaveFormat);
        if (mono.Length == 0) return;
        float target = WavEncoder.DisplayLevel(WavEncoder.Rms(mono));
        // 上升立刻跟上，下降慢慢退，看起來比較穩
        _level = target > _level ? target : _level * 0.82f + target * 0.18f;
        float level = _level;
        _dispatcher.BeginInvoke(() => LevelChanged?.Invoke(level));
    }
}
