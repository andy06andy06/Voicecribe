using System.Diagnostics;
using System.Globalization;

namespace Voicecribe.Core.Diagnostics;

/// <summary>量一次口述各階段花的時間，寫進紀錄檔：用來找出放開快捷鍵之後哪一段最慢。</summary>
public sealed class StageTimer
{
    public sealed record Stage(string Name, TimeSpan Duration);

    private readonly List<Stage> _stages = new();
    private readonly long _start;
    private long _last;

    /// <param name="start">開始的時間（<see cref="Stopwatch.GetTimestamp"/> 的值）；測試時可以自己給。</param>
    public StageTimer(long? start = null)
    {
        _start = start ?? Stopwatch.GetTimestamp();
        _last = _start;
    }

    public IReadOnlyList<Stage> Stages => _stages;

    /// <summary>從開始計時到最後一個階段結束。</summary>
    public TimeSpan Total => Stopwatch.GetElapsedTime(_start, _last);

    /// <summary>記下一個階段：從上一個階段結束（或開始計時）到現在。</summary>
    public void Mark(string name, long? now = null)
    {
        long time = now ?? Stopwatch.GetTimestamp();
        _stages.Add(new Stage(name, time > _last ? Stopwatch.GetElapsedTime(_last, time) : TimeSpan.Zero));
        if (time > _last) _last = time;
    }

    /// <summary>一行摘要，例如「口述計時：錄音 3.2 秒、音訊 100 KB｜轉文字 820 ms｜潤飾 1240 ms｜總共 2060 ms」。</summary>
    public string Summary(string title, IEnumerable<string>? details = null)
    {
        var detailList = details?.ToList() ?? new List<string>();
        var parts = new List<string> { detailList.Count == 0 ? title : title + "：" + string.Join("、", detailList) };
        parts.AddRange(_stages.Select(s => $"{s.Name} {Milliseconds(s.Duration)}"));
        parts.Add($"總共 {Milliseconds(Total)}");
        return string.Join("｜", parts);
    }

    /// <summary>錄音長度與上傳的音訊大小，例如「錄音 3.2 秒」「音訊 100 KB」。</summary>
    public static IReadOnlyList<string> RecordingDetails(double durationSeconds, int bytes) => new[]
    {
        "錄音 " + durationSeconds.ToString("0.0", CultureInfo.InvariantCulture) + " 秒",
        "音訊 " + Math.Round(bytes / 1024.0, MidpointRounding.AwayFromZero).ToString(CultureInfo.InvariantCulture) + " KB",
    };

    private static string Milliseconds(TimeSpan duration) =>
        Math.Round(duration.TotalMilliseconds, MidpointRounding.AwayFromZero).ToString(CultureInfo.InvariantCulture) + " ms";
}
