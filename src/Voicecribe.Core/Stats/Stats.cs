using System.Globalization;
using System.Text;
using Voicecribe.Core.Context;
using Voicecribe.Core.Models;

namespace Voicecribe.Core.Stats;

/// <summary>字數計算：中日韓文字每個字算 1，英文、數字以連續字串算 1 個詞。</summary>
public static class WordCounter
{
    public static int Count(string? text)
    {
        if (string.IsNullOrEmpty(text)) return 0;
        int total = 0;
        bool inWord = false;
        foreach (Rune rune in text.EnumerateRunes())
        {
            if (IsCjk(rune.Value))
            {
                total++;
                inWord = false;
            }
            else if (Rune.IsLetter(rune) || (rune.Value >= '0' && rune.Value <= '9') || (rune.Value == '\'' && inWord))
            {
                if (!inWord)
                {
                    total++;
                    inWord = true;
                }
            }
            else
            {
                inWord = false;
            }
        }
        return total;
    }

    internal static bool IsCjk(int v) =>
        v is >= 0x4E00 and <= 0x9FFF      // CJK Unified Ideographs
          or >= 0x3400 and <= 0x4DBF      // Extension A
          or >= 0x20000 and <= 0x2EBEF    // Extensions B–F
          or >= 0xF900 and <= 0xFAFF      // Compatibility Ideographs
          or >= 0x3040 and <= 0x309F      // Hiragana
          or >= 0x30A0 and <= 0x30FF      // Katakana
          or >= 0xAC00 and <= 0xD7AF;     // Hangul
}

public sealed record DictationStats(
    int TotalDictations,
    int TotalWords,
    /// <summary>總口述（錄音）秒數。</summary>
    double TotalDuration,
    /// <summary>和打字相比節省的秒數。</summary>
    double TimeSaved,
    /// <summary>平均口述速度（字／分鐘）。</summary>
    double AverageWpm,
    /// <summary>目前連續使用天數（今天沒用的話從昨天往回算）。</summary>
    int StreakDays,
    /// <summary>有使用的天數。</summary>
    int ActiveDays,
    /// <summary>最長連續使用天數。</summary>
    int LongestStreak)
{
    public static readonly DictationStats Empty = new(0, 0, 0, 0, 0, 0, 0, 0);
}

/// <summary>熱力圖的一格（一天）。Level：0 = 沒有使用，1–4 = 由少到多。</summary>
public sealed record HeatmapDay(DateOnly Date, int Words, int Level, bool IsFuture);

/// <summary>熱力圖的一欄（一週，週日到週六）。</summary>
public sealed record HeatmapWeek(IReadOnlyList<HeatmapDay> Days)
{
    public DateOnly StartDate => Days[0].Date;
}

/// <summary>某個 App 類別的使用占比。</summary>
public sealed record CategoryShare(AppCategory Category, int Words, double Fraction);

public static class StatsCalculator
{
    private static DateOnly DayOf(DateTimeOffset date, TimeZoneInfo zone) =>
        DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(date, zone).DateTime);

    public static DictationStats Compute(IReadOnlyCollection<HistoryEntry> entries, double typingWpm = 40,
        DateTimeOffset? now = null, TimeZoneInfo? zone = null)
    {
        if (entries.Count == 0) return DictationStats.Empty;
        zone ??= TimeZoneInfo.Local;
        var today = DayOf(now ?? DateTimeOffset.Now, zone);

        int words = entries.Sum(e => WordCounter.Count(e.Text));
        double duration = entries.Sum(e => Math.Max(0, e.Duration));
        double typingSeconds = typingWpm > 0 ? words / typingWpm * 60 : 0;
        double saved = Math.Max(0, typingSeconds - duration);
        double wpm = duration > 0 ? words / (duration / 60) : 0;
        var days = entries.Select(e => DayOf(e.Date, zone)).ToHashSet();

        return new DictationStats(
            entries.Count, words, duration, saved, wpm,
            Streak(days, today), days.Count, LongestStreak(days));
    }

    public static int Streak(IReadOnlySet<DateOnly> days, DateOnly today)
    {
        var day = today;
        if (!days.Contains(day))
        {
            day = day.AddDays(-1);
            if (!days.Contains(day)) return 0;
        }
        int count = 0;
        while (days.Contains(day))
        {
            count++;
            day = day.AddDays(-1);
        }
        return count;
    }

    public static int LongestStreak(IEnumerable<DateOnly> days)
    {
        var sorted = days.Distinct().Order().ToList();
        if (sorted.Count == 0) return 0;
        int longest = 1, current = 1;
        for (int i = 1; i < sorted.Count; i++)
        {
            current = sorted[i] == sorted[i - 1].AddDays(1) ? current + 1 : 1;
            longest = Math.Max(longest, current);
        }
        return longest;
    }

    /// <summary>熱力圖資料：最近 <paramref name="weeks"/> 週，每週從週日開始，最後一週包含今天。</summary>
    public static IReadOnlyList<HeatmapWeek> Heatmap(IEnumerable<HistoryEntry> entries, int weeks,
        DateTimeOffset? now = null, TimeZoneInfo? zone = null, int weeksBack = 0)
    {
        if (weeks <= 0) return [];
        zone ??= TimeZoneInfo.Local;
        var wordsByDay = new Dictionary<DateOnly, int>();
        foreach (var entry in entries)
        {
            var day = DayOf(entry.Date, zone);
            wordsByDay[day] = wordsByDay.GetValueOrDefault(day) + WordCounter.Count(entry.Text);
        }

        var today = DayOf(now ?? DateTimeOffset.Now, zone);
        var thisWeekStart = today.AddDays(-(int)today.DayOfWeek); // DayOfWeek.Sunday = 0
        // 翻頁只移動顯示的範圍，「今天」不變：以前的日子都不是未來
        var lastWeekStart = thisWeekStart.AddDays(-7 * weeksBack);
        var firstWeekStart = lastWeekStart.AddDays(-7 * (weeks - 1));
        var thresholds = LevelThresholds(wordsByDay.Values);

        var result = new List<HeatmapWeek>(weeks);
        for (int w = 0; w < weeks; w++)
        {
            var days = new List<HeatmapDay>(7);
            for (int d = 0; d < 7; d++)
            {
                var date = firstWeekStart.AddDays(w * 7 + d);
                int words = wordsByDay.GetValueOrDefault(date);
                days.Add(new HeatmapDay(date, words, Level(words, thresholds), date > today));
            }
            result.Add(new HeatmapWeek(days));
        }
        return result;
    }

    /// <summary>用有使用的日子的字數分佈（25%、50%、75%）切出 4 個等級。</summary>
    internal static int[] LevelThresholds(IEnumerable<int> values)
    {
        var sorted = values.Where(v => v > 0).Order().ToArray();
        if (sorted.Length == 0) return [];
        int Percentile(double p) => sorted[Math.Min(sorted.Length - 1, (int)((sorted.Length - 1) * p))];
        return [Percentile(0.25), Percentile(0.5), Percentile(0.75)];
    }

    internal static int Level(int words, int[] thresholds)
    {
        if (words <= 0) return 0;
        if (thresholds.Length != 3) return 1;
        if (words <= thresholds[0]) return 1;
        if (words <= thresholds[1]) return 2;
        if (words <= thresholds[2]) return 3;
        return 4;
    }

    /// <summary>依前景 App 類別統計字數占比，由多到少排序。</summary>
    public static IReadOnlyList<CategoryShare> CategoryBreakdown(IEnumerable<HistoryEntry> entries)
    {
        var words = new Dictionary<AppCategory, int>();
        foreach (var entry in entries)
        {
            var category = AppCategories.ForProcess(entry.AppId);
            words[category] = words.GetValueOrDefault(category) + WordCounter.Count(entry.Text);
        }
        int total = words.Values.Sum();
        if (total == 0) return [];
        return words
            .Where(p => p.Value > 0)
            .Select(p => new CategoryShare(p.Key, p.Value, (double)p.Value / total))
            .OrderByDescending(s => s.Words)
            .ThenBy(s => s.Category.ToString(), StringComparer.Ordinal)
            .ToList();
    }
}
