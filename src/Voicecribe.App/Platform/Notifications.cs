using System.IO;
using System.Security;
using System.Windows;
using Microsoft.Win32;
using Windows.Data.Xml.Dom;
using Windows.UI.Notifications;

namespace Voicecribe.App.Platform;

/// <summary>
/// Windows 原生通知：出現在螢幕右下角，之後留在通知中心，和其他 App 的通知一樣。
/// 沒有打包成 Store App 的程式，要先在登錄檔登記一個名稱（AppUserModelId）和圖示，通知才知道顯示成誰。
/// 顯示失敗（例如系統關閉了這個 App 的通知）時回傳 false，由呼叫的地方改用系統匣氣泡。
/// </summary>
public static class Notifications
{
    public const string AppId = "Voicecribe.App";
    private const string RegistryPath = @"Software\Classes\AppUserModelId\" + AppId;

    /// <summary>上一次顯示失敗的原因（測試用）。</summary>
    internal static string? LastFailure { get; private set; }

    public static bool TryShow(string title, string text)
    {
        try
        {
            Register();
            var xml = new XmlDocument();
            xml.LoadXml(
                "<toast><visual><binding template=\"ToastGeneric\">" +
                $"<text>{SecurityElement.Escape(title)}</text>" +
                $"<text>{SecurityElement.Escape(text)}</text>" +
                "</binding></visual></toast>");
            var notifier = ToastNotificationManager.CreateToastNotifier(AppId);
            if (ReadSetting(notifier) is { } setting && setting != NotificationSetting.Enabled)
            {
                LastFailure = "setting = " + setting;
                Log.Info($"Windows 通知未啟用（{setting}），改用系統匣通知");
                return false;
            }
            notifier.Show(new ToastNotification(xml) { ExpirationTime = DateTimeOffset.Now.AddDays(1) });
            LastFailure = null;
            return true;
        }
        catch (Exception ex)
        {
            LastFailure = $"{ex.GetType().Name}: {ex.Message}";
            Log.Error("無法顯示 Windows 通知", ex);
            return false;
        }
    }

    /// <summary>
    /// 使用者是否允許這個 App 的通知。還沒送過通知的桌面 App 讀這個值會失敗（Element not found），
    /// 這時當作允許，照樣送出。
    /// </summary>
    private static NotificationSetting? ReadSetting(ToastNotifier notifier)
    {
        try { return notifier.Setting; }
        catch (Exception ex)
        {
            Log.Info($"讀不到通知設定（{ex.Message}），照樣送出");
            return null;
        }
    }

    /// <summary>通知中心裡這個 App 目前有幾則通知（測試用）。</summary>
    internal static int HistoryCount()
    {
        try { return ToastNotificationManager.History.GetHistory(AppId).Count; }
        catch { return -1; }
    }

    internal static void ClearHistory()
    {
        try { ToastNotificationManager.History.Clear(AppId); }
        catch { }
    }

    /// <summary>登記通知顯示的名稱與圖示（解除安裝時由安裝程式刪掉）。</summary>
    private static void Register()
    {
        using var key = Registry.CurrentUser.CreateSubKey(RegistryPath);
        key.SetValue("DisplayName", "Voicecribe");
        if (IconPath() is { } icon) key.SetValue("IconUri", icon);
    }

    /// <summary>通知用的 App 圖示：從程式內的資源寫到 %LOCALAPPDATA%\Voicecribe。</summary>
    private static string? IconPath()
    {
        try
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Voicecribe");
            var path = Path.Combine(dir, "notification-icon.png");
            if (File.Exists(path)) return path;
            var resource = Application.GetResourceStream(new Uri("pack://application:,,,/Voicecribe;component/Assets/Voicecribe.png"));
            if (resource is null) return null;
            Directory.CreateDirectory(dir);
            using (var file = File.Create(path))
            using (var stream = resource.Stream)
                stream.CopyTo(file);
            return path;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }
}
