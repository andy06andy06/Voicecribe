using Voicecribe.Core.Seasons;
using Xunit;

namespace Voicecribe.Core.Tests;

public class HolidaysTests
{
    [Theory]
    [InlineData(2026, 12, 20, 0, 0)]
    [InlineData(2026, 12, 24, 12, 0)]
    [InlineData(2026, 12, 25, 8, 30)]
    [InlineData(2026, 12, 26, 23, 59)]
    [InlineData(2027, 12, 22, 9, 0)]
    public void ChristmasSeasonIsDecember20Through26(int year, int month, int day, int hour, int minute)
    {
        Assert.True(Holidays.IsChristmasSeason(new DateTime(year, month, day, hour, minute, 0)));
    }

    [Theory]
    [InlineData(2026, 12, 19, 23, 59)]
    [InlineData(2026, 12, 27, 0, 0)]
    [InlineData(2026, 12, 31, 12, 0)]
    [InlineData(2027, 1, 1, 0, 0)]
    [InlineData(2026, 11, 25, 12, 0)]
    [InlineData(2026, 6, 20, 12, 0)]
    public void OtherDaysAreNotChristmasSeason(int year, int month, int day, int hour, int minute)
    {
        Assert.False(Holidays.IsChristmasSeason(new DateTime(year, month, day, hour, minute, 0)));
    }
}
