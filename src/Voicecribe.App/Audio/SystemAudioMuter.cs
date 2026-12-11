using NAudio.CoreAudioApi;

namespace Voicecribe.App.Audio;

/// <summary>口述時把系統預設的播放裝置靜音，結束後還原（只還原自己設定的靜音）。</summary>
public sealed class SystemAudioMuter
{
    private MMDevice? _device;

    public bool IsMutedByUs => _device is not null;

    public void Mute()
    {
        if (_device is not null) return;
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            if (!enumerator.HasDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia)) return;
            var device = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            if (device.AudioEndpointVolume.Mute)
            {
                device.Dispose(); // 原本就是靜音，結束時也不要動它
                return;
            }
            device.AudioEndpointVolume.Mute = true;
            _device = device;
        }
        catch
        {
            // 靜音失敗不影響口述
        }
    }

    public void Restore()
    {
        var device = _device;
        _device = null;
        if (device is null) return;
        try
        {
            device.AudioEndpointVolume.Mute = false;
        }
        catch
        {
        }
        finally
        {
            device.Dispose();
        }
    }
}
