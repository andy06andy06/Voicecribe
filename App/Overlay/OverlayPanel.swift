import AppKit
import Combine
import SwiftUI

/// 底部提示卡片的種類。
enum OverlayToast: Equatable {
    /// 「轉錄已取消 ［撤銷］」
    case cancelled
    /// 焦點不在輸入欄位時：「複製最後的轉錄」＋文字＋［複製］
    case copyFallback(String)
    /// 一般訊息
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
    /// 目前卡片會顯示多久（「已取消」卡片的倒數線用）。
    @Published var toastDuration: TimeInterval = 0
    /// 每顯示一張新卡片就加一，讓同類型的卡片也會重新出現、重新倒數。
    @Published var toastToken = 0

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

/// 管理畫面底部中央的錄音膠囊與提示卡片。
///
/// 狀態切換時，panel 先放大到「舊內容與新內容都放得下」的大小，讓 SwiftUI 在裡面做變形動畫；
/// 動畫結束後再縮回新內容的大小，所以平常 panel 只蓋住膠囊本身，不會擋住下方 App 的點擊。
/// 內容貼齊 panel 的底部中央，panel 也以底部中央為基準定位，所以調整大小時內容不會跳動。
@MainActor
final class OverlayController {
    let model = OverlayModel()
    private let panel: OverlayPanel
    private let host: FirstMouseHostingView<AnyView>
    private var hideTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?

    /// 內容底部到螢幕可用區域底部的距離（另外還有 Metrics.overlayInset 的陰影空間）。
    private static let bottomMargin: CGFloat = 14
    /// 狀態切換動畫的長度，之後才把 panel 縮回新內容的大小。
    private static let settleDelay: UInt64 = 450_000_000
    /// 消失動畫的長度，之後才把 panel 收起來。
    private static let hideDelay: UInt64 = 260_000_000

    init() {
        panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60))
        host = FirstMouseHostingView(rootView: AnyView(OverlayView().environmentObject(model)))
        panel.contentView = host
    }

    var state: OverlayState { model.state }

    func show(_ state: OverlayState) {
        hideTask?.cancel()
        hideTask = nil
        if state == .listening { model.resetLevels() }
        present(state)
    }

    /// 顯示提示卡片，幾秒後自動消失。
    func showToast(_ toast: OverlayToast, duration: TimeInterval) {
        model.toastDuration = duration
        model.toastToken &+= 1
        show(.toast(toast))
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide(animated: true)
        }
    }

    /// 隱藏。animated 時先縮小淡出，再把 panel 收起來。
    func hide(animated: Bool = true) {
        hideTask?.cancel()
        hideTask = nil
        settleTask?.cancel()
        settleTask = nil
        guard panel.isVisible else {
            model.state = .hidden
            return
        }
        guard animated else {
            model.state = .hidden
            panel.orderOut(nil)
            return
        }
        withAnimation(Motion.overlayExit) {
            model.state = .hidden
        }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.hideDelay)
            guard !Task.isCancelled, let self else { return }
            self.panel.orderOut(nil)
        }
    }

    func push(level: Float) {
        model.push(level: level)
    }

    // MARK: - 大小與位置

    private func present(_ newState: OverlayState) {
        settleTask?.cancel()
        settleTask = nil

        let target = measure(newState)
        let wasVisible = panel.isVisible
        // 已經顯示時留在同一個螢幕，避免錄音中移動滑鼠到另一個螢幕時膠囊跳過去。
        let screen = wasVisible ? (panel.screen ?? Self.screenUnderMouse()) : Self.screenUnderMouse()
        let current = wasVisible ? panel.frame.size : .zero
        let transitional = NSSize(
            width: max(target.width, current.width),
            height: max(target.height, current.height)
        )

        place(size: transitional, on: screen)
        panel.alphaValue = 1
        if !wasVisible { panel.orderFrontRegardless() }

        withAnimation(Motion.overlay) {
            model.state = newState
        }

        guard transitional != target else { return }
        settleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.settleDelay)
            guard !Task.isCancelled, let self, self.panel.isVisible else { return }
            self.place(size: target, on: screen)
        }
    }

    /// 用一個暫時的 hosting view 量出某個狀態需要的大小（含陰影空間）。
    private func measure(_ state: OverlayState) -> NSSize {
        let measuring = NSHostingView(rootView: OverlayMeasureView(state: state).environmentObject(model))
        var size = measuring.fittingSize
        // 寬度取偶數，置中時才不會出現半像素的位移。
        size.width = (max(size.width, 40) / 2).rounded(.up) * 2
        size.height = max(size.height, 30).rounded(.up)
        return size
    }

    /// 把 panel 放在螢幕可用區域的底部中央。
    private func place(size: NSSize, on screen: NSScreen?) {
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let origin = NSPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: visible.minY + Self.bottomMargin
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private static func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }
}
