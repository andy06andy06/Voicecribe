import AppKit
import Combine
import SwiftUI

/// 底部提示卡片的種類。
enum OverlayToast: Equatable {
    /// 「轉錄已取消 ［撤銷］」
    case cancelled
    /// 焦點不在輸入欄位時：「複製最後的轉錄」＋文字＋［複製］
    case copyFallback(String)
    /// 一般訊息（例如潤飾失敗已插入原始轉寫）
    case info(String)
    /// 錯誤訊息
    case error(String)
}

enum OverlayState: Equatable {
    case hidden
    case listening
    case thinking
    case toast(OverlayToast)
}

@MainActor
final class OverlayModel: ObservableObject {
    static let barCount = 13

    @Published var state: OverlayState = .hidden
    @Published var levels: [CGFloat] = Array(repeating: 0, count: OverlayModel.barCount)
    /// 成功插入後的縮小淡出動畫。
    @Published var isDismissing = false

    // 使用者在膠囊或卡片上的操作，由 AppCoordinator 設定。
    var onCancel: () -> Void = {}
    var onConfirm: () -> Void = {}
    var onUndo: () -> Void = {}
    var onCopy: (String) -> Void = { _ in }
    var onClose: () -> Void = {}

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

/// 不會搶走焦點的浮動視窗：在所有桌面與全螢幕 App 上方顯示。
/// 是 nonactivating panel，所以點膠囊上的按鈕時，前景 App 仍保有焦點。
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
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 讓第一次點擊就能按到按鈕（不需要先點一下讓視窗取得焦點）。
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 管理畫面底部中央的錄音膠囊與提示卡片。panel 的大小會隨內容調整，不會擋住下方 App 的點擊。
@MainActor
final class OverlayController {
    let model = OverlayModel()
    private let panel: OverlayPanel
    private let host: FirstMouseHostingView<AnyView>
    private var hideTask: Task<Void, Never>?

    private static let bottomMargin: CGFloat = 18

    init() {
        panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60))
        host = FirstMouseHostingView(rootView: AnyView(OverlayView().environmentObject(model)))
        panel.contentView = host
    }

    var state: OverlayState { model.state }

    func show(_ state: OverlayState) {
        hideTask?.cancel()
        hideTask = nil
        model.isDismissing = false
        if state == .listening { model.resetLevels() }
        model.state = state
        resizeAndPosition()
        panel.alphaValue = 1
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// 顯示提示卡片，幾秒後自動消失。
    func showToast(_ toast: OverlayToast, duration: TimeInterval) {
        show(.toast(toast))
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide(animated: true)
        }
    }

    /// 隱藏。animated 時先縮小淡出（插入成功時使用）。
    func hide(animated: Bool = false) {
        hideTask?.cancel()
        hideTask = nil
        guard panel.isVisible else {
            model.state = .hidden
            return
        }
        guard animated else {
            model.state = .hidden
            panel.orderOut(nil)
            return
        }
        model.isDismissing = true
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self else { return }
            self.model.state = .hidden
            self.model.isDismissing = false
            self.panel.orderOut(nil)
        }
    }

    func push(level: Float) {
        model.push(level: level)
    }

    /// 依內容大小調整 panel，放在滑鼠所在螢幕的底部中央。
    private func resizeAndPosition() {
        host.layoutSubtreeIfNeeded()
        var size = host.fittingSize
        size.width = max(size.width, 40)
        size.height = max(size.height, 30)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: visible.minY + Self.bottomMargin
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}
