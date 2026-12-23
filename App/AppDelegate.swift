import AppKit
import Combine
import SwiftUI
import VoicecribeCore

@main
@MainActor
enum VoicecribeMain {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private(set) var state: AppState!
    private(set) var permissions: PermissionsModel!
    private(set) var coordinator: AppCoordinator!
    private(set) var updater: AutoUpdater!

    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?
    /// 開場動畫：每次打開主視窗時播一次。
    private let launchSplash = LaunchSplashTrigger()
    private let settingsRequest = SettingsRequest()
    /// 自動更新後重新開啟時，第一次打開不播開場動畫（會跳出更新說明）。
    private var skipLaunchAnimation = false
    /// 這次更新後還沒給使用者看的「更新內容」；下次打開主視窗時顯示，顯示後才記下目前的版本。
    private var pendingWhatsNew: [WhatsNew.Release] = []
    /// 自動更新後「輔助使用」的授權沒了：打開主視窗時先提示重新允許，再顯示更新內容。
    private var permissionNoticePending = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 在背景先載入簡轉繁資料，第一次口述時就不用等。
        ChineseConverter.preload()
        state = AppState()
        permissions = PermissionsModel()
        coordinator = AppCoordinator(state: state, permissions: permissions)
        updater = AutoUpdater(state: state) { [weak self] in self?.coordinator.isBusy ?? true }

        installMainMenu()
        installStatusItem()
        coordinator.start()
        updater.start()

        state.$settings
            .map { ($0.appearance, $0.showInDock) }
            .removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] appearance, _ in
                self?.applyAppearance(appearance)
                self?.updateActivationPolicy()
            }
            .store(in: &cancellables)

        // 「在選單列顯示」：關閉時隱藏選單列圖示。Dock 也關閉時，從 Finder 或 Spotlight 再開一次 App 就會打開主視窗。
        state.$settings
            .map(\.showInMenuBar)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                self?.statusItem.isVisible = visible
            }
            .store(in: &cancellables)

        prepareWhatsNew()
        let justUpdated = CommandLine.arguments.contains(AutoUpdater.updatedArgument)
        skipLaunchAnimation = justUpdated
        // 權限都還在時不跳更新提示，只顯示更新內容
        permissionNoticePending = justUpdated && !permissions.accessibility
        if (justUpdated && (permissionNoticePending || !pendingWhatsNew.isEmpty))
            || !state.settings.onboardingCompleted || !permissions.allGranted {
            showMainWindow()
        }
    }

    // MARK: - 更新後的提示

    /// 比對上次打開時的版本，找出要顯示的「更新內容」。沒有要顯示的就直接記下目前的版本。
    private func prepareWhatsNew() {
        let current = AutoUpdater.currentVersion
        pendingWhatsNew = WhatsNew.releases(
            lastSeen: state.settings.lastSeenVersion,
            current: current,
            isExistingUser: state.settings.onboardingCompleted
        )
        if pendingWhatsNew.isEmpty, state.settings.lastSeenVersion != current.description {
            state.settings.lastSeenVersion = current.description
        }
    }

    /// 打開主視窗後：需要時先提示重新允許「輔助使用」，再顯示更新內容。開場動畫播完才跳出來。
    private func presentLaunchNotices(after delay: TimeInterval) {
        guard permissionNoticePending || !pendingWhatsNew.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let window = self.mainWindow, window.isVisible, window.attachedSheet == nil,
                      self.state.settings.onboardingCompleted else { return }
                if self.permissionNoticePending {
                    self.permissionNoticePending = false
                    self.showPermissionNotice(on: window) { [weak self] in self?.showWhatsNew(on: window) }
                } else {
                    self.showWhatsNew(on: window)
                }
            }
        }
    }

    /// 自動更新後「輔助使用」的授權沒了（例如從本機簽章的舊版更新）：請使用者重新允許。
    private func showPermissionNotice(on window: NSWindow, then next: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = "Voicecribe 已更新到 \(AutoUpdater.currentVersion)"
        alert.informativeText = "macOS 會把新版當成新的 App，請重新允許「輔助使用」，快捷鍵和輸入文字才會恢復。\n\n如果系統設定裡已經有 Voicecribe 而且是開著的，請先用「−」把它刪掉，再按「重新允許」加回來。"
        alert.addButton(withTitle: "重新允許")
        alert.addButton(withTitle: "稍後")
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.permissions.accessibility, response == .alertFirstButtonReturn {
                    self.permissions.requestAccessibility()
                }
                next()
            }
        }
    }

    /// 「更新內容」：列出上次打開之後每一版的新功能。顯示後記下目前的版本，之後不再顯示。
    private func showWhatsNew(on window: NSWindow) {
        guard !pendingWhatsNew.isEmpty, window.attachedSheet == nil else { return }
        let releases = pendingWhatsNew
        pendingWhatsNew = []
        state.settings.lastSeenVersion = AutoUpdater.currentVersion.description

        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: WhatsNewView.width, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let view = WhatsNewView(releases: releases) { [weak window, weak sheet] in
            guard let window, let sheet else { return }
            window.endSheet(sheet)
        }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        sheet.contentViewController = host
        window.beginSheet(sheet)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    // MARK: - 主視窗

    func showMainWindow() {
        if mainWindow == nil {
            let root = MainView()
                .environmentObject(state)
                .environmentObject(launchSplash)
                .environmentObject(settingsRequest)
                .environmentObject(permissions)
                .environmentObject(updater)
                .environment(\.coordinator, coordinator)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Voicecribe"
            // 標題列不顯示名稱；title 仍保留給「視窗」選單與 Mission Control 使用。
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.contentMinSize = Metrics.windowMinSize
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: root)
            window.center()
            window.setFrameAutosaveName("VoicecribeMainWindow")
            // 舊版存下的視窗可能比現在的最小寬度窄，還原後放大到最小尺寸。
            let minFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: Metrics.windowMinSize))
            if window.frame.width < minFrame.width || window.frame.height < minFrame.height {
                var frame = window.frame
                frame.size.width = max(frame.width, minFrame.width)
                frame.size.height = max(frame.height, minFrame.height)
                window.setFrame(frame, display: false)
            }
            window.delegate = self
            mainWindow = window
        }
        // 視窗原本沒顯示（第一次打開，或關掉後再打開）時播開場動畫；已經開著或縮到 Dock 時不播。
        // 還沒完成引導時直接顯示引導畫面。
        var splashPlayed = false
        if let window = mainWindow, !window.isVisible, !window.isMiniaturized {
            if !skipLaunchAnimation && state.settings.onboardingCompleted && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                launchSplash.play()
                splashPlayed = true
            }
            skipLaunchAnimation = false
        }
        // 開啟主視窗時暫時顯示在 Dock，關閉後再依設定隱藏。
        NSApp.setActivationPolicy(.regular)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        presentLaunchNotices(after: splashPlayed ? LaunchSplashView.duration + 0.15 : 0.3)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        DispatchQueue.main.async { [weak self] in self?.updateActivationPolicy() }
    }

    /// 「在 Dock 中顯示」開啟時一律顯示；關閉時只有主視窗開著才顯示。
    private func updateActivationPolicy() {
        let windowVisible = mainWindow?.isVisible ?? false
        let policy: NSApplication.ActivationPolicy = (state.settings.showInDock || windowVisible) ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: - 選單列

    private func installStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // 和 App 圖示相同的主體（四條音波＋三條文字線），單色樣板圖：跟著選單列深淺自動變黑或變白。
        // 不管錄音中或轉寫中都用同一個圖示。
        statusItem.button?.image = Self.statusBarImage()
        let menu = NSMenu()
        menu.delegate = self
        // 自己決定哪些項目能按；不關掉的話，系統會把「轉寫中…」變成可以按
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    /// 選單列圖示：App 圖示主體的單色版本，畫成向量，任何解析度都清楚。
    private static func statusBarImage() -> NSImage {
        // 圖示原始座標：512 × 512 的圖示中，主體在 (110, 150) 起、292 × 210 的範圍
        let glyph = CGRect(x: 110, y: 150, width: 292, height: 210)
        let size = NSSize(width: 22, height: 16)
        let image = NSImage(size: size, flipped: true) { bounds in
            let scale = min(bounds.width / glyph.width, bounds.height / glyph.height)
            let offsetX = (bounds.width - glyph.width * scale) / 2
            let offsetY = (bounds.height - glyph.height * scale) / 2
            let bars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                // 音波
                (117, 226, 21, 60), (153, 185, 21, 141), (190, 155, 21, 200), (227, 201, 21, 110),
                // 文字線
                (280, 196, 116, 21), (280, 245, 96, 21), (280, 294, 65, 21),
            ]
            NSColor.black.setFill()
            for (x, y, w, h) in bars {
                let rect = CGRect(
                    x: offsetX + (x - glyph.minX) * scale,
                    y: offsetY + (y - glyph.minY) * scale,
                    width: w * scale,
                    height: h * scale
                )
                let radius = 10.5 * scale
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Voicecribe"
        return image
    }

    /// 每次打開選單時重建，讓項目反映目前狀態。
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleTitle: String
        switch state.phase {
        case .idle: toggleTitle = "開始聽寫"
        case .recording: toggleTitle = "結束聽寫"
        case .processing: toggleTitle = "轉寫中…"
        }
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleDictation), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.isEnabled = state.phase != .processing
        menu.addItem(toggleItem)

        if !coordinator.isHotkeyActive {
            let warning = NSMenuItem(title: "⚠️ 快捷鍵未啟用：請授權「輔助使用」", action: #selector(openMainWindow), keyEquivalent: "")
            warning.target = self
            menu.addItem(warning)
        }

        menu.addItem(.separator())

        if !state.history.isEmpty {
            let copy = NSMenuItem(title: "複製最近一次結果", action: #selector(copyLast), keyEquivalent: "")
            copy.target = self
            menu.addItem(copy)
            menu.addItem(.separator())
        }

        let open = NSMenuItem(title: "開啟 Voicecribe…", action: #selector(openMainWindow), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let settings = NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "結束 Voicecribe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func toggleDictation() {
        coordinator.toggle()
    }

    @objc private func openMainWindow() {
        showMainWindow()
    }

    /// 「輔助說明」：打開 GitHub 上的說明（README）。
    @objc private func openHelp() {
        if let url = URL(string: "https://github.com/andy06andy06/Voicecribe#readme") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 「設定…」（⌘,）：打開主視窗，再打開設定。
    @objc private func openSettings() {
        showMainWindow()
        settingsRequest.pending = true
    }

    @objc private func copyLast() {
        guard let last = state.history.first else { return }
        coordinator.copy(last.kind == .ask ? (last.answer ?? last.text) : last.text)
    }

    // MARK: - 主選單（讓主視窗裡的文字欄位可以用 ⌘C、⌘V 等快捷鍵）

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "關於 Voicecribe", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: "設定…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隱藏 Voicecribe", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隱藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "全部顯示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "結束 Voicecribe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "編輯")
        editMenu.addItem(withTitle: "還原", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪下", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷貝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "貼上", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全選", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "視窗")
        windowMenu.addItem(withTitle: "關閉", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "縮到最小", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "縮放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "將此 App 的所有視窗移到最前", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        // 「輔助說明」選單：系統會自動加上搜尋選單項目的欄位
        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "輔助說明")
        let guide = helpMenu.addItem(withTitle: "Voicecribe 使用說明", action: #selector(openHelp), keyEquivalent: "")
        guide.target = self
        helpItem.submenu = helpMenu
        mainMenu.addItem(helpItem)

        NSApp.mainMenu = mainMenu
        // 讓系統在「視窗」選單列出開著的視窗、在「輔助說明」加上搜尋欄位
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }
}

// MARK: - 讓 SwiftUI 畫面取得 coordinator

private struct CoordinatorKey: EnvironmentKey {
    static let defaultValue: AppCoordinator? = nil
}

extension EnvironmentValues {
    var coordinator: AppCoordinator? {
        get { self[CoordinatorKey.self] }
        set { self[CoordinatorKey.self] = newValue }
    }
}
