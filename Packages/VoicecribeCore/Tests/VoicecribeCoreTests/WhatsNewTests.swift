import XCTest
@testable import VoicecribeCore

final class WhatsNewTests: XCTestCase {
    private func versions(_ releases: [WhatsNew.Release]) -> [String] {
        releases.map(\.version.description)
    }

    func testListsVersionsAfterLastSeenNewestFirst() {
        let result = WhatsNew.releases(lastSeen: "1.0.5", current: AppVersion(1, 0, 8), isExistingUser: true)
        XCTAssertEqual(versions(result), ["1.0.8", "1.0.7", "1.0.6"])
    }

    func testNothingWhenVersionUnchangedOrDowngraded() {
        XCTAssertTrue(WhatsNew.releases(lastSeen: "1.0.8", current: AppVersion(1, 0, 8), isExistingUser: true).isEmpty)
        XCTAssertTrue(WhatsNew.releases(lastSeen: "1.0.9", current: AppVersion(1, 0, 8), isExistingUser: true).isEmpty)
    }

    func testWithoutRecordOnlyExistingUsersSeeCurrentVersion() {
        XCTAssertEqual(versions(WhatsNew.releases(lastSeen: nil, current: AppVersion(1, 0, 9), isExistingUser: true)), ["1.0.9"])
        XCTAssertTrue(WhatsNew.releases(lastSeen: nil, current: AppVersion(1, 0, 9), isExistingUser: false).isEmpty)
    }

    func testUnreadableLastSeenShowsNothing() {
        XCTAssertTrue(WhatsNew.releases(lastSeen: "abc", current: AppVersion(1, 0, 9), isExistingUser: true).isEmpty)
    }

    func testReleasesAreNewestFirstAndConcise() {
        let all = WhatsNew.releases
        XCTAssertEqual(all.map(\.version), all.map(\.version).sorted(by: >))
        for release in all {
            XCTAssertFalse(release.items.isEmpty, release.id)
            for item in release.items {
                XCTAssertLessThanOrEqual(item.title.count, 10, item.title)
                XCTAssertLessThanOrEqual(item.detail.count, 40, item.detail)
            }
        }
    }

    func testLastSeenVersionRoundTripsAndDefaultsToNil() throws {
        var s = AppSettings()
        XCTAssertNil(s.lastSeenVersion)
        s.lastSeenVersion = "1.0.9"
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.lastSeenVersion, "1.0.9")
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertNil(old.lastSeenVersion)
    }
}
