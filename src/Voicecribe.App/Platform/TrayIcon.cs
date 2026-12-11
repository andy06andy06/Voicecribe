using System.Windows;
using Forms = System.Windows.Forms;

namespace Voicecribe.App.Platform;

/// <summary>系統匣圖示與右鍵選單。</summary>
public sealed class TrayIcon : IDisposable
{
    private readonly Forms.NotifyIcon _icon;
    private readonly Forms.ToolStripMenuItem _dictateItem;
    private bool _balloonShown;

    public TrayIcon(AppServices services)
    {
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("開啟 Voicecribe", null, (_, _) => services.ShowMain());
        _dictateItem = new Forms.ToolStripMenuItem("開始口述", null, (_, _) => services.Coordinator.Toggle());
        menu.Items.Add(_dictateItem);
        menu.Items.Add("複製最後的轉錄", null, (_, _) => services.Coordinator.CopyLastTranscript());
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("設定…", null, (_, _) => services.ShowSettings(null));
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("結束 Voicecribe", null, (_, _) => services.Quit());

        _icon = new Forms.NotifyIcon
        {
            Icon = LoadIcon(),
            Text = "Voicecribe",
            ContextMenuStrip = menu,
            Visible = true,
        };
        _icon.MouseClick += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Left) services.ShowMain();
        };

        services.Coordinator.StateChanged += state =>
        {
            _dictateItem.Text = state == DictationState.Recording ? "結束口述" : "開始口述";
            _dictateItem.Enabled = state != DictationState.Processing;
            _icon.Text = state switch
            {
                DictationState.Recording => "Voicecribe – 口述中",
                DictationState.Processing => "Voicecribe – 轉文字中",
                _ => "Voicecribe",
            };
        };
    }

    /// <summary>第一次把主視窗關掉時，提醒程式還在系統匣。</summary>
    public void ShowStillRunningHint()
    {
        if (_balloonShown) return;
        _balloonShown = true;
        _icon.ShowBalloonTip(4000, "Voicecribe 仍在執行", "可以從右下角的系統匣圖示開啟或結束。", Forms.ToolTipIcon.None);
    }

    public void Dispose()
    {
        _icon.Visible = false;
        _icon.Dispose();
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
