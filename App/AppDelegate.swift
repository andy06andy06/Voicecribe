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

    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 在背景先載入簡轉繁資料，第一次口述時就不用等。
        ChineseConverter.preload()
        state = AppState()
        permissions = PermissionsModel()
        coordinator = AppCoordinator(state: state, permissions: permissions)

        installMainMenu()
        installStatusItem()
        coordinator.start()

        state.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in self?.updateStatusIcon(phase) }
            .store(in: &cancellables)

        state.$settings
            .map { ($0.appearance, $0.showInDock) }
            .removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] appearance, _ in
                self?.applyAppearance(appearance)
                self?.updateActivationPolicy()
            }
            .store(in: &cancellables)

        if !state.settings.onboardingCompleted || !permissions.allGranted {
            showMainWindow()
        }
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
                .environmentObject(permissions)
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
        // 開啟主視窗時暫時顯示在 Dock，關閉後再依設定隱藏。
        NSApp.setActivationPolicy(.regular)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
        updateStatusIcon(.idle)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateStatusIcon(_ phase: DictationPhase) {
        let symbol: String
        switch phase {
        case .idle: symbol = "waveform"
        case .recording: symbol = "waveform.circle.fill"
        case .processing: symbol = "ellipsis.circle"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Voicecribe")
        image?.isTemplate = true
        statusItem?.button?.image = image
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

        let open = NSMenuItem(title: "開啟 Voicecribe…", action: #selector(openMainWindow), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)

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

    @objc private func copyLast() {
        guard let last = state.history.first else { return }
        coordinator.copy(last.text)
    }

    // MARK: - 主選單（讓主視窗裡的文字欄位可以用 ⌘C、⌘V 等快捷鍵）

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "關於 Voicecribe", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隱藏 Voicecribe", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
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
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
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
