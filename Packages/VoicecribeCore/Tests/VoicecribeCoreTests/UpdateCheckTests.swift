import XCTest
@testable import VoicecribeCore

final class UpdateCheckTests: XCTestCase {
    private let sha = String(repeating: "ab", count: 32)

    private func release(
        tag: String = "v1.2.0",
        draft: Bool = false,
        prerelease: Bool = false,
        assets: [[String: Any]]? = nil
    ) -> Data {
        let defaultAssets: [[String: Any]] = [
            ["name": "Voicecribe-1.2.0-Setup.exe", "size": 50, "browser_download_url": "https://github.com/x/Voicecribe-1.2.0-Setup.exe"],
            ["name": "Voicecribe-1.2.0.dmg", "size": 1234, "digest": "sha256:\(sha.uppercased())",
             "browser_download_url": "https://github.com/x/Voicecribe-1.2.0.dmg"],
        ]
        let root: [String: Any] = [
            "tag_name": tag, "draft": draft, "prerelease": prerelease, "assets": assets ?? defaultAssets,
        ]
        return try! JSONSerialization.data(withJSONObject: root)
    }

    func testParsesVersions() {
        XCTAssertEqual(AppVersion("v1.2.3"), AppVersion(1, 2, 3))
        XCTAssertEqual(AppVersion("1.2"), AppVersion(1, 2, 0))
        XCTAssertEqual(AppVersion("2"), AppVersion(2, 0, 0))
        XCTAssertEqual(AppVersion(" V1.0.1-beta "), AppVersion(1, 0, 1))
        XCTAssertEqual(AppVersion("1.0.1.7"), AppVersion(1, 0, 1))
        XCTAssertNil(AppVersion(""))
        XCTAssertNil(AppVersion(nil))
        XCTAssertNil(AppVersion("abc"))
        XCTAssertNil(AppVersion("1..2"))
        XCTAssertNil(AppVersion("1.-2.0"))
        XCTAssertEqual(AppVersion(1, 2, 3).description, "1.2.3")
    }

    func testComparesVersions() {
        XCTAssertLessThan(AppVersion(1, 0, 1), AppVersion(1, 0, 2))
        XCTAssertLessThan(AppVersion(1, 9, 9), AppVersion(1, 10, 0))
        XCTAssertLessThan(AppVersion(0, 9, 0), AppVersion(1, 0, 0))
        XCTAssertFalse(AppVersion(1, 0, 0) < AppVersion(1, 0, 0))
    }

    func testFindsNewerDMG() throws {
        let info = try XCTUnwrap(UpdateCheck.parseLatest(release(), current: AppVersion(1, 0, 1)))
        XCTAssertEqual(info.version, AppVersion(1, 2, 0))
        XCTAssertEqual(info.tag, "v1.2.0")
        XCTAssertEqual(info.fileName, "Voicecribe-1.2.0.dmg")
        XCTAssertEqual(info.downloadURL.absoluteString, "https://github.com/x/Voicecribe-1.2.0.dmg")
        XCTAssertEqual(info.size, 1234)
        XCTAssertEqual(info.sha256, sha)
    }

    func testIgnoresSameOrOlderVersion() throws {
        XCTAssertNil(try UpdateCheck.parseLatest(release(), current: AppVersion(1, 2, 0)))
        XCTAssertNil(try UpdateCheck.parseLatest(release(), current: AppVersion(2, 0, 0)))
    }

    func testIgnoresDraftAndPrerelease() throws {
        XCTAssertNil(try UpdateCheck.parseLatest(release(draft: true), current: AppVersion(1, 0, 0)))
        XCTAssertNil(try UpdateCheck.parseLatest(release(prerelease: true), current: AppVersion(1, 0, 0)))
    }

    func testFallsBackToAnyDMG() throws {
        let assets: [[String: Any]] = [
            ["name": "Voicecribe-mac.dmg", "size": 10, "browser_download_url": "https://github.com/x/Voicecribe-mac.dmg"],
        ]
        let info = try XCTUnwrap(UpdateCheck.parseLatest(release(assets: assets), current: AppVersion(1, 0, 0)))
        XCTAssertEqual(info.fileName, "Voicecribe-mac.dmg")
        XCTAssertNil(info.sha256)
    }

    func testPrefersExactNameOverOtherDMG() throws {
        let assets: [[String: Any]] = [
            ["name": "Other.dmg", "browser_download_url": "https://github.com/x/Other.dmg"],
            ["name": "Voicecribe-1.2.0.dmg", "browser_download_url": "https://github.com/x/Voicecribe-1.2.0.dmg"],
        ]
        let info = try XCTUnwrap(UpdateCheck.parseLatest(release(assets: assets), current: AppVersion(1, 0, 0)))
        XCTAssertEqual(info.fileName, "Voicecribe-1.2.0.dmg")
        XCTAssertEqual(info.size, 0)
    }

    func testNoDMGMeansNoUpdate() throws {
        let assets: [[String: Any]] = [
            ["name": "Voicecribe-1.2.0-Setup.exe", "browser_download_url": "https://github.com/x/a.exe"],
        ]
        XCTAssertNil(try UpdateCheck.parseLatest(release(assets: assets), current: AppVersion(1, 0, 0)))
    }

    func testRejectsNonHTTPSDownload() throws {
        let assets: [[String: Any]] = [
            ["name": "Voicecribe-1.2.0.dmg", "browser_download_url": "http://github.com/x/Voicecribe-1.2.0.dmg"],
        ]
        XCTAssertNil(try UpdateCheck.parseLatest(release(assets: assets), current: AppVersion(1, 0, 0)))
    }

    func testIgnoresMalformedDigest() throws {
        let assets: [[String: Any]] = [
            ["name": "Voicecribe-1.2.0.dmg", "digest": "sha256:xyz",
             "browser_download_url": "https://github.com/x/Voicecribe-1.2.0.dmg"],
        ]
        let info = try XCTUnwrap(UpdateCheck.parseLatest(release(assets: assets), current: AppVersion(1, 0, 0)))
        XCTAssertNil(info.sha256)
    }

    func testBadTagMeansNoUpdate() throws {
        XCTAssertNil(try UpdateCheck.parseLatest(release(tag: "latest"), current: AppVersion(1, 0, 0)))
    }

    func testInvalidJSONThrows() {
        XCTAssertThrowsError(try UpdateCheck.parseLatest(Data("not json".utf8), current: AppVersion(1, 0, 0)))
        XCTAssertThrowsError(try UpdateCheck.parseLatest(Data("[]".utf8), current: AppVersion(1, 0, 0)))
    }

    func testSHA256AndVerify() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vc-update-\(UUID().uuidString).bin")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertEqual(try UpdateCheck.sha256(of: file), expected)
        XCTAssertNoThrow(try UpdateCheck.verify(file, size: 3, sha256: expected.uppercased()))
        XCTAssertNoThrow(try UpdateCheck.verify(file, size: 0, sha256: nil))
        XCTAssertThrowsError(try UpdateCheck.verify(file, size: 4, sha256: nil))
        XCTAssertThrowsError(try UpdateCheck.verify(file, size: 3, sha256: String(repeating: "0", count: 64)))
    }

    func testAutoUpdateSettingDefaultsOnAndRoundTrips() throws {
        XCTAssertTrue(AppSettings().autoUpdate)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(old.autoUpdate)
        var s = AppSettings()
        s.autoUpdate = false
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertFalse(back.autoUpdate)
    }
}
