using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using Voicecribe.App.Controls;
using Voicecribe.App.Platform;

namespace Voicecribe.App.Views;

/// <summary>
/// 首頁：大標題＋分享按鈕、儀表板（HomeDashboard）。
/// 主視窗的最小寬度剛好放得下這個版面，所以不再切換成上下排列。
/// </summary>
public partial class HomeView : UserControl
{
    /// <summary>儀表板需要的最小內容寬度（主視覺卡左右兩半、三張統計卡、活躍度與使用情境並排）。主視窗的最小寬度依這個值計算。</summary>
    public const double MinContentWidth = 760;
    /// <summary>頁面左右留白（和 XAML 的 Page Margin 一致）。</summary>
    public const double PageHorizontalMargin = 28;
    /// <summary>頁面捲軸的寬度（Styles.xaml 的 ScrollBar Width）。</summary>
    public const double ScrollBarWidth = 8;

    private readonly AppServices _services;
    private readonly HomeDashboard _dashboard;
    private BitmapSource? _shareImage;
    /// <summary>看不到時有變動：等下次顯示再重畫。</summary>
    private bool _dirty;
    /// <summary>上次重畫的日期；跨過午夜時連續天數會變，要重畫。</summary>
    private DateTime _builtOn;

    public HomeView(AppServices services)
    {
        _services = services;
        InitializeComponent();
        _dashboard = new HomeDashboard(services);
        DashboardHost.Content = _dashboard;
        _services.State.HistoryChanged += Invalidate;
        // 只有打字速度和快捷鍵會影響首頁；其他設定改動不用重畫
        _services.State.SettingsChanged += (old, updated) =>
        {
            if (old.TypingWpm != updated.TypingWpm || !old.DictationHotkeys.SequenceEqual(updated.DictationHotkeys))
                Invalidate();
        };
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible && (_dirty || _builtOn != DateTime.Today)) Refresh();
        };
        Refresh();
    }

    /// <summary>看得到就馬上重畫，看不到就記下來等顯示時再畫。</summary>
    private void Invalidate()
    {
        if (IsVisible) Refresh();
        else _dirty = true;
    }

    private void Refresh()
    {
        _dirty = false;
        _builtOn = DateTime.Today;
        HolidayTag.Visibility = Festive.Christmas ? Visibility.Visible : Visibility.Collapsed;
        _dashboard.Refresh();
    }

    /// <summary>截圖測試用：馬上重畫（例如切換節日裝飾之後）。</summary>
    internal void RefreshForTesting() => Refresh();

    // ---- 分享 ----

    private void OnShareClick(object sender, RoutedEventArgs e)
    {
        if (SharePopup.IsOpen)
        {
            SharePopup.IsOpen = false;
            return;
        }
        ShareMessage.Visibility = Visibility.Collapsed;
        try
        {
            _shareImage = ShareImage.Render(_services);
            SharePreview.Source = _shareImage;
        }
        catch (Exception ex)
        {
            Log.Error("產生分享圖片失敗", ex);
            _shareImage = null;
            SharePreview.Source = null;
            ShowShareMessage("無法產生圖片。");
        }
        // 選單的右邊對齊分享按鈕的右邊（選單外框左右各留 12 給陰影）
        SharePopup.HorizontalOffset = ShareButton.ActualWidth - 300 - 12;
        SharePopup.IsOpen = true;
    }

    private void OnSharePopupOpened(object? sender, EventArgs e) => CopyImageButton.Focus();

    private void OnSharePopupKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.C && Keyboard.Modifiers == System.Windows.Input.ModifierKeys.Control)
        {
            OnCopyImage(sender, e);
            e.Handled = true;
        }
        else if (e.Key == Key.Escape)
        {
            SharePopup.IsOpen = false;
            e.Handled = true;
        }
    }

    private void OnCopyImage(object sender, RoutedEventArgs e)
    {
        if (_shareImage is null) return;
        try
        {
            Clipboard.SetImage(_shareImage);
            ShowShareMessage("已複製圖片，可以直接貼到訊息或文件裡。");
        }
        catch (Exception ex)
        {
            Log.Error("複製分享圖片失敗", ex);
            ShowShareMessage("剪貼簿正在被其他程式使用，請再試一次。");
        }
    }

    private void OnSaveImage(object sender, RoutedEventArgs e)
    {
        if (_shareImage is null) return;
        var dialog = new Microsoft.Win32.SaveFileDialog
        {
            Filter = "PNG 圖片|*.png",
            DefaultExt = ".png",
            FileName = ShareImage.FileName(DateTime.Now),
            AddExtension = true,
        };
        SharePopup.IsOpen = false;
        if (dialog.ShowDialog(Window.GetWindow(this)) != true) return;
        try
        {
            ShareImage.SavePng(_shareImage, dialog.FileName);
        }
        catch (Exception ex)
        {
            Log.Error("儲存分享圖片失敗", ex);
            MessageBox.Show(Window.GetWindow(this), "儲存失敗：" + ex.Message, "Voicecribe", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private void OnShareImage(object sender, RoutedEventArgs e)
    {
        if (_shareImage is null || Window.GetWindow(this) is not { } owner) return;
        string path = Path.Combine(Path.GetTempPath(), ShareImage.FileName(DateTime.Now));
        try
        {
            ShareImage.SavePng(_shareImage, path);
        }
        catch (Exception ex)
        {
            Log.Error("暫存分享圖片失敗", ex);
            ShowShareMessage("無法暫存圖片，請改用複製或儲存。");
            return;
        }
        if (ShareUi.Show(owner, path, "Voicecribe 口述成果"))
            SharePopup.IsOpen = false;
        else
            ShowShareMessage("這台電腦無法開啟 Windows 的分享視窗，請改用複製或儲存。");
    }

    private void ShowShareMessage(string text)
    {
        ShareMessage.Text = text;
        ShareMessage.Visibility = Visibility.Visible;
    }
}
