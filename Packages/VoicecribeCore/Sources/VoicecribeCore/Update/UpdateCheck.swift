import CryptoKit
import Foundation

/// 三段版本號（1.2.3），用來比較目前版本和 GitHub 上的最新版。
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int

    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// 把 "v1.2.3"、"1.2"、"1.2.3-beta" 之類的字串轉成版本號；格式不對時回傳 nil。
    public init?(_ text: String?) {
        guard var s = text?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" || $0 == " " }) {
            s = String(s[..<cut])
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let n = Int(part), n >= 0 else { return nil }
            numbers.append(n)
        }
        while numbers.count < 3 { numbers.append(0) }
        self.init(numbers[0], numbers[1], numbers[2])
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

/// GitHub Releases 上比目前版本新的 DMG。
public struct UpdateInfo: Equatable, Sendable {
    public var version: AppVersion
    public var tag: String
    public var fileName: String
    public var downloadURL: URL
    /// 檔案大小（位元組）；GitHub 沒提供時是 0。
    public var size: Int64
    /// 小寫十六進位的 SHA-256；GitHub 沒提供 digest 時是 nil。
    public var sha256: String?

    public init(version: AppVersion, tag: String, fileName: String, downloadURL: URL, size: Int64, sha256: String?) {
        self.version = version
        self.tag = tag
        self.fileName = fileName
        self.downloadURL = downloadURL
        self.size = size
        self.sha256 = sha256
    }
}

/// 檢查或下載更新失敗，message 是給使用者看的說明。
public struct UpdateError: LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// 查 GitHub 最新版（releases/latest，不含草稿與預先發行版），找出 Voicecribe-版本.dmg，
/// 下載後核對大小與 SHA-256（GitHub 有提供 digest 時）。
public enum UpdateCheck {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/andy06andy06/Voicecribe/releases/latest")!
    public static let userAgent = "Voicecribe-Updater"

    /// 解析 releases/latest 的 JSON；沒有比 current 新的 DMG 時回傳 nil。JSON 格式不對時丟出 UpdateError。
    public static func parseLatest(_ data: Data, current: AppVersion) throws -> UpdateInfo? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UpdateError("GitHub 回傳的版本資訊無法解析。")
        }
        if root["draft"] as? Bool == true || root["prerelease"] as? Bool == true { return nil }
        guard let tag = root["tag_name"] as? String,
              let latest = AppVersion(tag),
              latest > current,
              let assets = root["assets"] as? [[String: Any]] else { return nil }

        let expected = "Voicecribe-\(latest).dmg".lowercased()
        var match: [String: Any]?
        for asset in assets {
            guard let name = (asset["name"] as? String)?.lowercased() else { continue }
            if name == expected {
                match = asset
                break
            }
            if match == nil, name.hasSuffix(".dmg") { match = asset }
        }
        guard let chosen = match,
              let name = chosen["name"] as? String,
              let urlText = chosen["browser_download_url"] as? String,
              urlText.lowercased().hasPrefix("https://"),
              let url = URL(string: urlText) else { return nil }

        let size = (chosen["size"] as? NSNumber)?.int64Value ?? 0
        var sha: String?
        if let digest = chosen["digest"] as? String, digest.lowercased().hasPrefix("sha256:") {
            let value = digest.dropFirst("sha256:".count).trimmingCharacters(in: .whitespaces).lowercased()
            if value.count == 64, value.allSatisfy(\.isHexDigit) { sha = value }
        }
        return UpdateInfo(version: latest, tag: tag, fileName: name, downloadURL: url, size: size, sha256: sha)
    }

    /// 查有沒有新版。沒有任何 Release 時回傳 nil；連線或伺服器錯誤時丟出 UpdateError。
    public static func check(current: AppVersion, session: URLSession = .shared) async throws -> UpdateInfo? {
        var request = URLRequest(url: latestReleaseURL, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw UpdateError("無法連線到 GitHub 檢查更新。")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard (200..<300).contains(status) else {
            throw UpdateError("檢查更新失敗（HTTP \(status)）。")
        }
        return try parseLatest(data, current: current)
    }

    /// 下載 DMG 到 directory，核對大小與 SHA-256，回傳檔案位置。
    public static func download(_ info: UpdateInfo, to directory: URL, session: URLSession = .shared) async throws -> URL {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent((info.fileName as NSString).lastPathComponent)

        var request = URLRequest(url: info.downloadURL, timeoutInterval: 120)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let temp: URL
        let response: URLResponse
        do {
            (temp, response) = try await session.download(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw UpdateError("下載新版失敗：\(error.localizedDescription)")
        }
        defer { try? fm.removeItem(at: temp) }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw UpdateError("下載新版失敗（HTTP \(status)）。")
        }
        try verify(temp, size: info.size, sha256: info.sha256)

        try? fm.removeItem(at: destination)
        do {
            try fm.moveItem(at: temp, to: destination)
        } catch {
            throw UpdateError("無法儲存下載的新版：\(error.localizedDescription)")
        }
        return destination
    }

    /// 核對檔案大小（size 大於 0 時）與 SHA-256（有提供時）。不符合時丟出 UpdateError。
    public static func verify(_ file: URL, size: Int64, sha256 expected: String?) throws {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let actualSize = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
        if size > 0, actualSize != size {
            throw UpdateError("下載的檔案大小不對，已放棄這次更新。")
        }
        if let expected {
            guard let hash = try? sha256(of: file), hash == expected.lowercased() else {
                throw UpdateError("下載的檔案驗證失敗（SHA-256 不符），已放棄這次更新。")
            }
        }
    }

    /// 檔案的 SHA-256（小寫十六進位）。
    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
