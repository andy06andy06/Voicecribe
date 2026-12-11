namespace Voicecribe.Core.Models;

/// <summary>視窗上次的位置與大小（WPF 的裝置無關單位），下次開啟時還原。</summary>
public sealed record WindowBounds(double Left, double Top, double Width, double Height, bool Maximized = false)
{
    /// <summary>至少要有這麼多露在螢幕內，才算看得到、抓得到標題列。</summary>
    public const double MinVisibleWidth = 120;
    public const double MinVisibleHeight = 40;

    /// <summary>
    /// 把存下來的範圍調整成可以用的範圍：大小不小於最小尺寸、不大於螢幕；
    /// 如果視窗幾乎完全在螢幕外（例如外接螢幕拔掉了），回傳 null，讓呼叫端改用預設位置。
    /// </summary>
    /// <param name="screenLeft">所有螢幕合起來的範圍（虛擬螢幕）。</param>
    public WindowBounds? FitTo(double screenLeft, double screenTop, double screenWidth, double screenHeight,
        double minWidth, double minHeight)
    {
        if (!IsFinite(Left) || !IsFinite(Top) || !IsFinite(Width) || !IsFinite(Height)) return null;
        if (screenWidth <= 0 || screenHeight <= 0) return null;

        double width = Math.Min(Math.Max(Width, minWidth), Math.Max(minWidth, screenWidth));
        double height = Math.Min(Math.Max(Height, minHeight), Math.Max(minHeight, screenHeight));

        double visibleWidth = Math.Min(Left + width, screenLeft + screenWidth) - Math.Max(Left, screenLeft);
        // 只看標題列那一條：標題列在螢幕內才拖得動
        double titleTop = Math.Max(Top, screenTop);
        double visibleHeight = Math.Min(Top + MinVisibleHeight, screenTop + screenHeight) - titleTop;
        if (visibleWidth < MinVisibleWidth || visibleHeight < MinVisibleHeight / 2 || Top < screenTop - MinVisibleHeight / 2)
            return null;

        return this with { Width = width, Height = height };
    }

    private static bool IsFinite(double value) => !double.IsNaN(value) && !double.IsInfinity(value);
}
