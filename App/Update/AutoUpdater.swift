import AppKit
import Combine
import Foundation
import Security
import VoicecribeCore

/// 自動更新：啟動後 1 分鐘查一次 GitHub 最新版，之後每 24 小時一次；檢查或下載失敗時 1 小時後重試。
/// 有新版就在背景下載 DMG 並核對；下載好後，等沒在口述（也沒顯示直接問的回答）滿 1 分鐘，
/// 把 DMG 裡的新版複製到原本的位置，結束自己再重新開啟。
///
/// 只有放在「應用程式」資料夾（/Applications 或 ~/Applications）的那一份會更新；
/// 從 DMG 直接執行、或 Xcode 編譯的開發版本都不會動。
///
/// DMG 用固定的自簽憑證簽章（見 scripts/package-dmg.sh），新版和舊版的簽章身分相同，
/// macOS 會沿用麥克風和「輔助使用」的授權。
/// 如果簽章身分不同（例如舊版是本機簽章，或換了憑證），macOS 會把新版當成另一個 App：
/// 這時先用 tccutil 清掉舊版的那一筆（失敗也不影響更新），新版開啟後會提示使用者重新允許。
@MainActor
final class AutoUpdater: ObservableObject {
    enum Phase: Equatable {
        /// 不在「應用程式」資料夾裡，不能自動更新。
        case notInstalled
        case idle
        case checking
        case upToDate
        case downloading
        /// 新版已下載，等沒在口述時安裝。
        case ready
        case installing
        case failed
    }

    nonisolated static let updatedArgument = "--updated"
    private static let firstCheckDelay: TimeInterval = 60
    private static let checkInterval: TimeInterval = 24 * 3600
    /// 檢查或下載失敗（例如剛好沒網路）時，多久後重試。
    private static let retryInterval: TimeInterval = 3600
    /// 多久看一次是不是該檢查了。比 retryInterval 短，重試才不會晚一整個週期。
    private static let pollInterval: TimeInterval = 600
    private static let idleBeforeInstall: TimeInterval = 60

    @Published private(set) var phase: Phase
    @Published private(set) var availableVersion: AppVersion?
    @Published private(set) var errorMessage: String?

    private let state: AppState
    private let isBusy: () -> Bool
    private var checkTimer: Timer?
    private var installTimer: Timer?
    /// 下次自動檢查的時間。
    private var nextCheck = Date.distantPast
    private var idleSince: Date?
    /// 按過「立即更新」但當時正在口述或顯示回答：一空下來就安裝，不再等閒置 1 分鐘。
    @Published private(set) var installRequested = false
    private var dmgURL: URL?
    private var task: Task<Void, Never>?

    init(state: AppState, isBusy: @escaping () -> Bool) {
        self.state = state
        self.isBusy = isBusy
        phase = Self.isInstalledCopy() ? .idle : .notInstalled
    }

    static var currentVersion: AppVersion {
        AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? AppVersion(0, 0, 0)
    }

    /// 下載的 DMG 放在這裡；每次啟動時清掉上次留下的檔案。
    private static var updateDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("Voicecribe/Updates", isDirectory: true)
    }

    /// 是不是放在「應用程式」資料夾、而且可以覆寫的那一份。
    static func isInstalledCopy() -> Bool {
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        guard app.pathExtension == "app" else { return false }
        let parent = app.deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").standardizedFileURL.path
        guard parent == "/Applications" || parent == home else { return false }
        return FileManager.default.isWritableFile(atPath: parent)
            && FileManager.default.isWritableFile(atPath: app.path)
    }

    /// 開始定期檢查，並刪掉上次更新留下的 DMG。
    func start() {
        try? FileManager.default.removeItem(at: Self.updateDirectory)
        guard phase != .notInstalled, checkTimer == nil else { return }
        checkTimer = Timer.scheduledTimer(withTimeInterval: Self.firstCheckDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.checkIfDue()
                self.checkTimer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.checkIfDue() }
                }
            }
        }
    }

    private func checkIfDue() {
        if Date() >= nextCheck { check(manual: false) }
    }

    /// 立刻檢查（設定頁的「檢查更新」）。有新版會照樣下載、等閒置時安裝。
    func checkNow() {
        check(manual: true)
    }

    /// 新版已下載時立刻安裝（設定頁的「立即更新」）。正在口述或顯示回答時，等結束後馬上安裝。
    func installNow() {
        guard phase == .ready else { return }
        if isBusy() {
            installRequested = true
            startInstallTimer(interval: 1)
            return
        }
        install()
    }

    private func check(manual: Bool) {
        switch phase {
        case .notInstalled, .checking, .downloading, .ready, .installing: return
        default: break
        }
        if !manual && !state.settings.autoUpdate { return }

        nextCheck = Date().addingTimeInterval(Self.checkInterval)
        errorMessage = nil
        phase = .checking
        task?.cancel()
        task = Task { [weak self] in
            do {
                guard let info = try await UpdateCheck.check(current: Self.currentVersion) else {
                    self?.phase = .upToDate
                    return
                }
                self?.availableVersion = info.version
                self?.phase = .downloading
                let file = try await UpdateCheck.download(info, to: Self.updateDirectory)
                try Task.checkCancellation()
                guard let self else { return }
                self.dmgURL = file
                self.idleSince = nil
                self.phase = .ready
                self.startInstallTimer(interval: 15)
            } catch is CancellationError {
            } catch {
                guard let self else { return }
                self.nextCheck = Date().addingTimeInterval(Self.retryInterval)
                self.fail((error as? UpdateError)?.message ?? "檢查更新失敗：\(error.localizedDescription)")
            }
        }
    }

    private func startInstallTimer(interval: TimeInterval) {
        installTimer?.invalidate()
        installTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tryInstallWhenIdle() }
        }
    }

    private func tryInstallWhenIdle() {
        guard phase == .ready else { return }
        if installRequested {
            if !isBusy() { install() }
            return
        }
        guard state.settings.autoUpdate else { return }
        if isBusy() {
            idleSince = nil
            return
        }
        guard let since = idleSince else {
            idleSince = Date()
            return
        }
        if Date().timeIntervalSince(since) >= Self.idleBeforeInstall { install() }
    }

    private func install() {
        guard let dmg = dmgURL, FileManager.default.fileExists(atPath: dmg.path), let version = availableVersion else {
            fail("找不到下載的新版。")
            return
        }
        installTimer?.invalidate()
        installTimer = nil
        installRequested = false
        phase = .installing
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        let bundleID = Bundle.main.bundleIdentifier ?? "com.voicecribe.app"
        task = Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try Installer.replace(app: app, with: dmg, bundleID: bundleID, version: version)
                }.value
                Installer.relaunch(app: app)
                self?.quitForUpdate()
            } catch {
                self?.fail((error as? UpdateError)?.message ?? "安裝新版失敗：\(error.localizedDescription)")
            }
        }
    }

    /// 新版已經換好：結束這個行程，讓新版接手（重新開啟的指令會等這個行程結束）。
    /// 設定等工作表開著時，terminate 可能被擋下而停在「正在安裝」，所以先關掉所有工作表；
    /// 2 秒後還沒結束，就存好資料直接結束。
    private func quitForUpdate() {
        for window in NSApp.windows {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
        }
        NSApp.terminate(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [state] in
            MainActor.assumeIsolated { state.flushPendingSaves() }
            exit(0)
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        phase = .failed
    }

    /// 給設定頁顯示的狀態。
    var statusText: String {
        let version = availableVersion?.description ?? ""
        switch phase {
        case .notInstalled: return "只有放在「應用程式」資料夾、而且這個帳號可以修改的 Voicecribe 才能自動更新。"
        case .checking: return "正在檢查更新…"
        case .upToDate: return "已經是最新版本。"
        case .downloading: return "正在下載 \(version)…"
        case .ready:
            return installRequested
                ? "新版 \(version) 已下載，口述或回答結束後就會安裝並重新開啟。"
                : "新版 \(version) 已下載，沒在口述時會自動安裝並重新開啟。"
        case .installing: return "正在安裝 \(version)…"
        case .failed: return errorMessage ?? "檢查更新失敗。"
        case .idle: return "有新版本時自動下載，沒在口述時安裝並重新開啟。"
        }
    }
}

/// 實際換掉 App 的步驟，在背景執行緒跑。
private enum Installer {
    /// 掛載 DMG、檢查裡面的 App、複製到 App 旁邊，再用兩次 rename 換掉舊版。
    static func replace(app: URL, with dmg: URL, bundleID: String, version: AppVersion) throws {
        let fm = FileManager.default
        let mount = fm.temporaryDirectory.appendingPathComponent("voicecribe-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mount) }

        guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-noverify",
                                       "-mountpoint", mount.path, dmg.path]) == 0 else {
            throw UpdateError("無法打開下載的 DMG。")
        }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

        let source = mount.appendingPathComponent("Voicecribe.app", isDirectory: true)
        guard let info = NSDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist")) else {
            throw UpdateError("DMG 裡找不到 Voicecribe。")
        }
        guard info["CFBundleIdentifier"] as? String == bundleID,
              AppVersion(info["CFBundleShortVersionString"] as? String) == version else {
            throw UpdateError("DMG 裡的 App 和預期的版本不同，已放棄這次更新。")
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", source.path]) == 0 else {
            throw UpdateError("新版的簽章檢查失敗，已放棄這次更新。")
        }
        let keepsPermissions = sameSigningIdentity(installed: app, candidate: source)

        let parent = app.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".Voicecribe-new-\(UUID().uuidString).app", isDirectory: true)
        let old = parent.appendingPathComponent(".Voicecribe-old-\(UUID().uuidString).app", isDirectory: true)
        // 和打包腳本一樣，複製時不帶延伸屬性（包括隔離標記），避免簽章被弄壞。
        guard run("/usr/bin/ditto", ["--norsrc", "--noextattr", "--noqtn", source.path, staging.path]) == 0 else {
            try? fm.removeItem(at: staging)
            throw UpdateError("無法複製新版到「應用程式」資料夾。")
        }

        do {
            try fm.moveItem(at: app, to: old)
        } catch {
            try? fm.removeItem(at: staging)
            throw UpdateError("無法替換舊版：\(error.localizedDescription)")
        }
        do {
            try fm.moveItem(at: staging, to: app)
        } catch {
            try? fm.moveItem(at: old, to: app)
            try? fm.removeItem(at: staging)
            throw UpdateError("無法替換舊版：\(error.localizedDescription)")
        }
        try? fm.removeItem(at: old)

        // 簽章身分不同時，舊的「輔助使用」授權對新版無效；先清掉舊的那一筆，新版再請使用者重新允許。
        if !keepsPermissions {
            _ = run("/usr/bin/tccutil", ["reset", "Accessibility", bundleID])
        }
    }

    /// 新版是否符合目前這一版的簽章身分（Designated Requirement）。符合的話 macOS 會沿用授權。
    /// 本機簽章（ad-hoc）的身分是整個 App 的雜湊，每一版都不同，所以一定是 false。
    static func sameSigningIdentity(installed: URL, candidate: URL) -> Bool {
        var installedCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(installed as CFURL, [], &installedCode) == errSecSuccess,
              let installedCode else { return false }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(installedCode, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        var candidateCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(candidate as CFURL, [], &candidateCode) == errSecSuccess,
              let candidateCode else { return false }
        return SecStaticCodeCheckValidity(candidateCode, [], requirement) == errSecSuccess
    }

    /// 等這個行程結束後重新開啟 App。
    static func relaunch(app: URL) {
        let script = "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\" --args \(AutoUpdater.updatedArgument)"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? process.run()
    }

    /// 執行指令並等它結束，回傳結束代碼；無法執行時回傳 -1。
    @discardableResult
    static func run(_ path: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
