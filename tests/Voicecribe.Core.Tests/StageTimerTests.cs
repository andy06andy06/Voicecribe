using System.Diagnostics;
using Voicecribe.Core.Diagnostics;
using Xunit;

namespace Voicecribe.Core.Tests;

public class StageTimerTests
{
    private static long At(double seconds) => (long)Math.Round(seconds * Stopwatch.Frequency);

    [Fact]
    public void SummaryListsStagesAndTotal()
    {
        var timer = new StageTimer(At(100));
        timer.Mark("轉文字", At(100.82));
        timer.Mark("潤飾", At(102.06));
        Assert.Equal(new[] { "轉文字", "潤飾" }, timer.Stages.Select(s => s.Name));
        Assert.Equal(2060, timer.Total.TotalMilliseconds, 0);
        Assert.Equal(
            "口述計時：錄音 3.2 秒、音訊 100 KB｜轉文字 820 ms｜潤飾 1240 ms｜總共 2060 ms",
            timer.Summary("口述計時", StageTimer.RecordingDetails(3.24, 102_400)));
    }

    [Fact]
    public void SummaryWithoutDetailsOrStages()
    {
        var timer = new StageTimer(At(5));
        Assert.Equal("直接問計時｜總共 0 ms", timer.Summary("直接問計時"));
    }

    [Fact]
    public void TimeGoingBackwardsCountsAsZero()
    {
        var timer = new StageTimer(At(10));
        timer.Mark("轉文字", At(11));
        timer.Mark("簡轉繁", At(10.5));
        timer.Mark("潤飾", At(12));
        Assert.Equal(new[] { 1000.0, 0, 1000 }, timer.Stages.Select(s => Math.Round(s.Duration.TotalMilliseconds)));
        Assert.Equal(2000, timer.Total.TotalMilliseconds, 0);
    }
}
