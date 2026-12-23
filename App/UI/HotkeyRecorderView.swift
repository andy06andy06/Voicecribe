import AppKit
import SwiftUI
import VoicecribeCore

/// 快捷鍵設定：每組快捷鍵一個框（按鍵膠囊＋✕），框的右邊是「再加一個」。
///
/// - 按一下框：開始錄製，錄到的按鍵取代這一組。
/// - 按「再加一個」：開始錄製，錄到的按鍵新增為一組。
///
/// 錄製方式：
/// - 只按修飾鍵（例如 Fn、Right Option、Fn + Left Shift）：全部放開時，以「按過的修飾鍵」完成錄製。
/// - 修飾鍵加一般鍵（例如 ⌃⌥D）：按下一般鍵時完成錄製。
/// - 單獨按 Esc，或再按一下錄製中的框：取消錄製。
/// 錄製期間會暫停全域快捷鍵，避免觸發聽寫。
struct HotkeyRecorderView: View {
    @Binding var combos: [HotkeyCombo]
    /// 另一個功能已經在用的組合，錄到時拒絕。
    var reserved: [HotkeyCombo] = []
    /// 另一個功能的名稱，顯示在拒絕訊息裡（例如「直接問」）。
    var reservedLabel: String = ""
    @Environment(\.coordinator) private var coordinator

    /// 錄製的目標：取代第幾組，或新增一組。
    private enum Target: Equatable {
        case replace(Int)
        case add
    }

    @State private var target: Target?
    @State private var monitor: Any?
    @State private var held: Set<ModifierKey> = []
    @State private var peak: Set<ModifierKey> = []
    @State private var message: String?

    /// 快捷鍵框的寬度。
    static let boxWidth: CGFloat = 165

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(combos.enumerated()), id: \.element) { item in
                        ComboBox(
                            combo: item.element,
                            isRecording: target == .replace(item.offset),
                            prompt: prompt,
                            canDelete: combos.count > 1 && target == nil,
                            onTap: { toggleRecording(.replace(item.offset)) },
                            onDelete: { combos.removeAll { $0 == item.element } }
                        )
                        .transition(Motion.pop)
                    }
                    if target == .add {
                        ComboBox(
                            combo: nil,
                            isRecording: true,
                            prompt: prompt,
                            canDelete: false,
                            onTap: { stopRecording() },
                            onDelete: {}
                        )
                        .transition(Motion.pop)
                    }
                }
                .frame(width: Self.boxWidth)
                Button {
                    toggleRecording(.add)
                } label: {
                    Text(target == .add ? "取消" : "再加一個")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.15))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 260, alignment: .trailing)
                    .transition(Motion.reveal)
            }
        }
        .animation(Motion.standard, value: combos)
        .animation(Motion.quick, value: target)
        .animation(Motion.standard, value: message)
        .onDisappear { stopRecording() }
        // 錄到一半切到別的 App 或關掉視窗：停止錄製，否則全域快捷鍵會一直暫停
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stopRecording() }
    }

    /// 錄製中框裡顯示的文字。
    private var prompt: String {
        peak.isEmpty ? "請按下快捷鍵…" : currentPreview
    }

    private var currentPreview: String {
        HotkeyCombo(modifiers: peak).displayName + " …"
    }

    // MARK: - 錄製

    /// 按同一個目標一次開始、再一次取消；錄製中按別的目標就改錄那一個。
    private func toggleRecording(_ newTarget: Target) {
        if target == newTarget {
            stopRecording()
        } else {
            startRecording(newTarget)
        }
    }

    private func startRecording(_ newTarget: Target) {
        message = nil
        held = []
        peak = []
        target = newTarget
        guard monitor == nil else { return }
        coordinator?.setHotkeysPaused(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            handle(event)
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        if monitor != nil || target != nil {
            coordinator?.setHotkeysPaused(false)
        }
        monitor = nil
        target = nil
        held = []
        peak = []
    }

    /// 回傳 nil 代表吃掉這個事件，不讓視窗裡的其他元件收到。
    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .flagsChanged:
            // modifierFlags 的 rawValue 含裝置相關的左右鍵位元，可分辨 Left / Right。
            let now = ModifierKey.held(fromFlags: UInt64(event.modifierFlags.rawValue))
            held = now
            peak.formUnion(now)
            if now.isEmpty && !peak.isEmpty {
                finish(HotkeyCombo(modifiers: peak))
            }
            return nil

        case .keyDown:
            let keyCode = Int(event.keyCode)
            // 方向鍵等按鍵的事件也帶有 function 旗標，所以修飾鍵以 flagsChanged 追蹤到的為準。
            if keyCode == 0x35 && held.isEmpty {
                stopRecording()
                return nil
            }
            if event.isARepeat { return nil }
            let combo = HotkeyCombo(
                modifiers: held,
                keyCode: keyCode,
                keyLabel: Self.label(for: event)
            )
            finish(combo)
            return nil

        default:
            return event
        }
    }

    private func finish(_ combo: HotkeyCombo) {
        let replacing: Int?
        if case .replace(let index) = target, combos.indices.contains(index) {
            replacing = index
        } else {
            replacing = nil
        }
        let others = combos.enumerated().filter { $0.offset != replacing }.map(\.element)

        if !combo.isAcceptable {
            message = "「\(combo.displayName)」無法當快捷鍵：一般按鍵需要搭配修飾鍵（Fn、⌃、⌥、⇧、⌘），F1–F20 除外。"
        } else if others.contains(combo) {
            message = "「\(combo.displayName)」已經在清單裡了。"
        } else if reserved.contains(combo) {
            message = "「\(combo.displayName)」已經用在\(reservedLabel)了。"
        } else if let replacing {
            combos[replacing] = combo
            message = nil
        } else {
            combos.append(combo)
            message = nil
        }
        stopRecording()
    }

    /// 一般鍵的顯示文字。
    static func label(for event: NSEvent) -> String {
        let keyCode = Int(event.keyCode)
        if let name = specialKeyNames[keyCode] {
            return name
        }
        if let index = functionKeyOrder.firstIndex(of: keyCode) {
            return "F\(index + 1)"
        }
        let chars = event.charactersIgnoringModifiers ?? ""
        let trimmed = chars.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Key \(keyCode)" : trimmed.uppercased()
    }

    private static let specialKeyNames: [Int: String] = [
        0x31: "Space",
        0x24: "Return",
        0x4C: "Enter",
        0x30: "Tab",
        0x33: "Delete",
        0x75: "Forward Delete",
        0x35: "Esc",
        0x7B: "←",
        0x7C: "→",
        0x7D: "↓",
        0x7E: "↑",
        0x73: "Home",
        0x77: "End",
        0x74: "Page Up",
        0x79: "Page Down"
    ]

    /// F1–F20 的按鍵碼，依序排列。
    private static let functionKeyOrder: [Int] = [
        0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D,
        0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A
    ]
}

/// 一組快捷鍵的框：按鍵膠囊在左，✕ 在右；整個框可以按，按下去開始錄製。
/// combo 為 nil 時是「再加一個」的錄製框。
private struct ComboBox: View {
    let combo: HotkeyCombo?
    let isRecording: Bool
    let prompt: String
    let canDelete: Bool
    let onTap: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            if isRecording {
                Text(prompt)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else if let combo {
                FlowRow(spacing: 4) {
                    ForEach(Array(combo.parts.enumerated()), id: \.offset) { item in
                        KeyCap(label: item.element)
                    }
                }
            }
            Spacer(minLength: 0)
            if canDelete && !isRecording {
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("移除這組快捷鍵")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .fill(Color.primary.opacity(hovering || isRecording ? 0.06 : 0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .strokeBorder(
                    isRecording ? Color.accentColor : Color.primary.opacity(0.15),
                    style: StrokeStyle(lineWidth: isRecording ? 1.5 : 1)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
        .onTapGesture(perform: onTap)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .help(isRecording ? "按 Esc 或再按一下取消" : "按一下重新錄製這組快捷鍵")
    }
}

/// 簡單的換行排列：一列放不下就換到下一列。
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
