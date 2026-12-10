import AppKit
import Combine
import SwiftUI

enum OverlayState: Equatable {
    case hidden
    case listening
    case processing
    case message(String, isError: Bool)
}

@MainActor
final class OverlayModel: ObservableObject {
    static let barCount = 24

    @Published var state: OverlayState = .hidden
    @Published var levels: [CGFloat] = Array(repeating: 0, count: OverlayModel.barCount)
    @Published var recordingStart: Date?

    func push(level: Float) {
        var next = levels
        next.removeFirst()
        next.append(CGFloat(level))
        levels = next
    }

    func resetLevels() {
        levels = Array(repeating: 0, count: Self.barCount)
    }
}

/// 不會搶走焦點的浮動視窗：在所有桌面與全螢幕 App 上方顯示，滑鼠事件會穿透。
final class OverlayPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 管理畫面底部中央的錄音膠囊。
@MainActor
final class OverlayController {
    let model = OverlayModel()
    private let panel: OverlayPanel
    private var hideTask: Task<Void, Never>?

    private static let size = NSSize(width: 320, height: 72)
    private static let bottomMargin: CGFloat = 28

    init() {
        panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: Self.size))
        let host = NSHostingView(rootView: OverlayView().environmentObject(model))
        host.frame = NSRect(origin: .zero, size: Self.size)
        panel.contentView = host
    }

    func show(_ state: OverlayState) {
        hideTask?.cancel()
        hideTask = nil
        if state == .listening {
            model.resetLevels()
            model.recordingStart = Date()
        }
        model.state = state
        if !panel.isVisible {
            positionPanel()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    /// 顯示一則訊息，幾秒後自動消失。
    func flash(_ message: String, isError: Bool, duration: TimeInterval = 2.5) {
        show(.message(message, isError: isError))
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        model.state = .hidden
        model.recordingStart = nil
        panel.orderOut(nil)
    }

    func push(level: Float) {
        model.push(level: level)
    }

    /// 放在滑鼠所在螢幕的底部中央。
    private func positionPanel() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: visible.midX - Self.size.width / 2,
            y: visible.minY + Self.bottomMargin
        )
        panel.setFrame(NSRect(origin: origin, size: Self.size), display: true)
    }
}
