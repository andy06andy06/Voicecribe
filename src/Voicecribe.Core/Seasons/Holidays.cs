namespace Voicecribe.Core.Seasons;

/// <summary>
/// 節日：決定首頁和開場動畫要不要換上節日裝飾。只看使用者電腦的當地日期，不連網。
/// </summary>
public static class Holidays
{
    /// <summary>12 月 20 日到 26 日（含）算聖誕期間。</summary>
    public static bool IsChristmasSeason(DateTime localDate) =>
        localDate.Month == 12 && localDate.Day is >= 20 and <= 26;
}
