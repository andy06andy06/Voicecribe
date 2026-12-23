using System.Windows;
using Forms = System.Windows.Forms;

namespace Voicecribe.App.Platform;

/// <summary>系統匣圖示：左鍵開主視窗，右鍵開卡片（TrayFlyout）。</summary>
public sealed class TrayIcon : IDisposable
{
    private readonly Forms.NotifyIcon _icon;
    private readonly TrayFlyout _flyout;
    private bool _balloonShown;

    public TrayIcon(AppServices services)
    {
        _flyout = new TrayFlyout(services);
        _icon = new Forms.NotifyIcon
        {
            Icon = LoadIcon(),
            Text = "Voicecribe",
            Visible = true,
        };
        // 左鍵開主視窗；右鍵開自己畫的卡片（取代 Windows 原生的右鍵選單）
        _icon.MouseUp += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Left) services.ShowMain();
            else if (e.Button == Forms.MouseButtons.Right) _flyout.Toggle();
        };

        services.Coordinator.StateChanged += state =>
        {
            _icon.Text = state switch
            {
                DictationState.Recording => "Voicecribe – 口述中",
                DictationState.Processing => "Voicecribe – 轉文字中",
                _ => "Voicecribe",
            };
        };
    }

    /// <summary>右鍵卡片（測試截圖用）。</summary>
    internal TrayFlyout Flyout => _flyout;

    /// <summary>通知（例如「已更新到新版」）：用 Windows 原生通知，不行時改用系統匣氣泡。</summary>
    public void ShowBalloon(string title, string text)
    {
        if (!Notifications.TryShow(title, text))
            _icon.ShowBalloonTip(5000, title, text, Forms.ToolTipIcon.None);
    }

    /// <summary>第一次把主視窗關掉時，提醒程式還在系統匣。</summary>
    public void ShowStillRunningHint()
    {
        if (_balloonShown) return;
        _balloonShown = true;
        ShowBalloon("Voicecribe 仍在執行", "可以從右下角的系統匣圖示開啟或結束。");
    }

    public void Dispose()
    {
        _icon.Visible = false;
        _icon.Dispose();
        _flyout.CloseForExit();
    }

    private static System.Drawing.Icon LoadIcon()
    {
        try
        {
            var info = Application.GetResourceStream(new Uri("pack://application:,,,/Voicecribe;component/Assets/Voicecribe.ico"));
            if (info is not null)
            {
                using var stream = info.Stream;
                return new System.Drawing.Icon(stream, Forms.SystemInformation.SmallIconSize);
            }
        }
        catch
        {
        }
        return System.Drawing.SystemIcons.Application;
    }
}
