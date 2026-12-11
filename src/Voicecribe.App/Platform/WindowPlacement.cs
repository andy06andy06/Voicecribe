using System.IO;
using System.Windows;
using Voicecribe.Core.Models;
using Voicecribe.Core.Store;

namespace Voicecribe.App.Platform;

/// <summary>把視窗的位置與大小存成 JSON，下次開啟時還原。</summary>
public static class WindowPlacement
{
    /// <summary>
    /// 還原上次的大小（以及 <paramref name="restorePosition"/> 時的位置）。
    /// 存檔不存在、壞掉，或位置已經不在螢幕上（例如拔掉外接螢幕）時，維持視窗原本的預設值。
    /// </summary>
    public static void Restore(Window window, string path, bool restorePosition)
    {
        try
        {
            var saved = new JsonFileStore<WindowBounds>(path).Load(() => null!);
            var fitted = saved?.FitTo(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop,
                SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight, window.MinWidth, window.MinHeight);
            if (fitted is null) return;
            window.Width = fitted.Width;
            window.Height = fitted.Height;
            if (restorePosition)
            {
                window.WindowStartupLocation = WindowStartupLocation.Manual;
                window.Left = fitted.Left;
                window.Top = fitted.Top;
            }
            if (fitted.Maximized) window.WindowState = WindowState.Maximized;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }

    public static void Save(Window window, string path)
    {
        // 最大化或最小化時，Left／Top／Width／Height 不是一般狀態的大小，改用 RestoreBounds
        var rect = window.WindowState == WindowState.Normal
            ? new Rect(window.Left, window.Top, window.Width, window.Height)
            : window.RestoreBounds;
        if (rect.IsEmpty || double.IsNaN(rect.Width) || double.IsNaN(rect.Left) || rect.Width <= 0 || rect.Height <= 0) return;
        try
        {
            new JsonFileStore<WindowBounds>(path).Save(new WindowBounds(rect.Left, rect.Top, rect.Width, rect.Height,
                window.WindowState == WindowState.Maximized));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }
}
