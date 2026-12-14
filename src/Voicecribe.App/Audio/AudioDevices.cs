using Microsoft.Win32;
using NAudio.CoreAudioApi;
using Voicecribe.Core.Audio;

namespace Voicecribe.App.Audio;

public sealed record AudioDeviceInfo(string Id, string Name)
{
    /// <summary>實體麥克風（不是會議軟體或混音軟體建立的虛擬裝置）。</summary>
    public bool IsPhysical => !MicrophoneFilter.IsVirtual(Name);
}

public static class AudioDevices
{
    /// <summary>目前可用的麥克風。</summary>
    public static IReadOnlyList<AudioDeviceInfo> Microphones()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            return enumerator.EnumerateAudioEndPoints(DataFlow.Capture, DeviceState.Active)
                .Select(d =>
                {
                    using (d) return new AudioDeviceInfo(d.ID, d.FriendlyName);
                })
                .ToList();
        }
        catch
        {
            return [];
        }
    }

    /// <summary>系統預設麥克風的名稱；沒有麥克風時回傳 null。</summary>
    public static string? DefaultMicrophoneName()
    {
        try
        {
            using var device = Resolve(null);
            return device?.FriendlyName;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>取得指定的麥克風；找不到時用系統預設。沒有任何麥克風時回傳 null。</summary>
    public static MMDevice? Resolve(string? deviceId)
    {
        using var enumerator = new MMDeviceEnumerator();
        if (!string.IsNullOrEmpty(deviceId))
        {
            try
            {
                var device = enumerator.GetDevice(deviceId);
                if (device.State == DeviceState.Active) return device;
                device.Dispose();
            }
            catch
            {
                // 裝置已移除，改用預設
            }
        }
        try
        {
            return enumerator.HasDefaultAudioEndpoint(DataFlow.Capture, Role.Communications)
                ? enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications)
                : enumerator.HasDefaultAudioEndpoint(DataFlow.Capture, Role.Console)
                    ? enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Console)
                    : null;
        }
        catch
        {
            return null;
        }
    }
}

/// <summary>Windows「設定 → 隱私權 → 麥克風」的狀態。</summary>
public static class MicrophonePermission
{
    private const string ConsentStore = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone";

    /// <summary>
    /// 是否被隱私設定擋住：整台電腦關閉麥克風、目前使用者關閉麥克風，或關閉「讓桌面應用程式存取麥克風」。
    /// 讀不到設定時當作允許。
    /// </summary>
    public static bool IsBlocked()
    {
        static bool Denied(RegistryKey root, string path)
        {
            try
            {
                using var key = root.OpenSubKey(path);
                return string.Equals(key?.GetValue("Value") as string, "Deny", StringComparison.OrdinalIgnoreCase);
            }
            catch
            {
                return false;
            }
        }

        return Denied(Registry.LocalMachine, ConsentStore)
            || Denied(Registry.CurrentUser, ConsentStore)
            || Denied(Registry.CurrentUser, ConsentStore + @"\NonPackaged");
    }

    public static void OpenSettings()
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:privacy-microphone")
            {
                UseShellExecute = true,
            });
        }
        catch
        {
            // 沒有設定 App（例如精簡版系統）時不處理
        }
    }
}
