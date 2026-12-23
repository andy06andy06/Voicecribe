import XCTest
@testable import VoicecribeCore

final class StageTimerTests: XCTestCase {
    func testSummaryListsStagesAndTotal() {
        var timer = StageTimer(now: 100)
        timer.mark("轉文字", now: 100.82)
        timer.mark("潤飾", now: 102.06)
        XCTAssertEqual(timer.stages.map(\.name), ["轉文字", "潤飾"])
        XCTAssertEqual(timer.total, 2.06, accuracy: 0.0001)
        XCTAssertEqual(
            timer.summary("口述計時", details: StageTimer.recordingDetails(duration: 3.24, bytes: 102_400)),
            "口述計時：錄音 3.2 秒、音訊 100 KB｜轉文字 820 ms｜潤飾 1240 ms｜總共 2060 ms"
        )
    }

    func testSummaryWithoutDetailsOrStages() {
        let timer = StageTimer(now: 5)
        XCTAssertEqual(timer.summary("直接問計時"), "直接問計時｜總共 0 ms")
    }

    func testTimeGoingBackwardsCountsAsZero() {
        var timer = StageTimer(now: 10)
        timer.mark("轉文字", now: 11)
        timer.mark("簡轉繁", now: 10.5)
        timer.mark("潤飾", now: 12)
        XCTAssertEqual(timer.stages.map(\.seconds), [1, 0, 1])
        XCTAssertEqual(timer.total, 2, accuracy: 0.0001)
    }
}
