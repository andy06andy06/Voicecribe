import XCTest
@testable import VoicecribeCore

final class HolidaysTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testChristmasSeasonIsDecember20Through26() {
        for day in [date(2026, 12, 20, 0, 0), date(2026, 12, 24), date(2026, 12, 25, 8, 30),
                    date(2026, 12, 26, 23, 59), date(2027, 12, 22, 9, 0)] {
            XCTAssertTrue(Holidays.isChristmasSeason(day, calendar: calendar), "\(day)")
        }
    }

    func testOtherDaysAreNotChristmasSeason() {
        for day in [date(2026, 12, 19, 23, 59), date(2026, 12, 27, 0, 0), date(2026, 12, 31),
                    date(2027, 1, 1, 0, 0), date(2026, 11, 25), date(2026, 6, 20)] {
            XCTAssertFalse(Holidays.isChristmasSeason(day, calendar: calendar), "\(day)")
        }
    }

    func testUsesTheCalendarsTimeZone() {
        // 台北 12/27 早上 7 點，在 UTC 還是 12/26 晚上 11 點
        let morning = date(2026, 12, 27, 7, 0)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertFalse(Holidays.isChristmasSeason(morning, calendar: calendar))
        XCTAssertTrue(Holidays.isChristmasSeason(morning, calendar: utc))
    }
}
