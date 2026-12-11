import AppKit
import SwiftUI
import VoicecribeCore

/// 快捷鍵設定：每組快捷鍵顯示成按鍵膠囊，旁邊有 ✕；最後是「再加一個」。
///
/// 錄製方式：
/// - 只按修飾鍵（例如 Fn、Right Option、Fn + Left Shift）：全部放開時，以「按過的修飾鍵」完成錄製。
/// - 修飾鍵加一般鍵（例如 ⌃⌥D）：按下一般鍵時完成錄製。
/// - 單獨按 Esc：取消錄製。
/// 錄製期間會暫停全域快捷鍵，避免觸發聽寫。
struct HotkeyRecorderView: View {
    @Binding var combos: [HotkeyCombo]
    @Environment(\.coordinator) private var coordinator

    @State private var recording = false
    @State private var monitor: Any?
    @State private var held: Set<ModifierKey> = []
    @State private var peak: Set<ModifierKey> = []
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowRow(spacing: 8) {
                ForEach(combos, id: \.self) { combo in
                    ComboChip(
                        combo: combo,
                        canDelete: combos.count > 1,
                        onDelete: { combos.removeAll { $0 == combo } }
                    )
                    .transition(Motion.pop)
                }
                if recording {
                    Text(peak.isEmpty ? "請按下新的快捷鍵…（Esc 取消）" : currentPreview)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        )
                    Button("取消") { stopRecording() }
                        .buttonStyle(.borderless)
                } else {
                    Button {
                        startRecording()
                    } label: {
                        Label("再加一個", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                }
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(Motion.reveal)
            }
        }
        .animation(Motion.standard, value: combos)
        .animation(Motion.quick, value: recording)
        .animation(Motion.standard, value: message)
        .onDisappear { stopRecording() }
    }

    private var currentPreview: String {
        HotkeyCombo(modifiers: peak).displayName + " …"
    }

    // MARK: - 錄製

    private func startRecording() {
        guard monitor == nil else { return }
        message = nil
        held = []
        peak = []
        recording = true
        coordinator?.setHotkeysPaused(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            handle(event)
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if recording {
            coordinator?.setHotkeysPaused(false)
        }
        recording = false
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
        if !combo.isAcceptable {
            message = "「\(combo.displayName)」無法當快捷鍵：一般按鍵需要搭配修飾鍵（Fn、⌃、⌥、⇧、⌘），F1–F20 除外。"
        } else if combos.contains(combo) {
            message = "「\(combo.displayName)」已經在清單裡了。"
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

/// 一組快捷鍵：每個按鍵一個 KeyCap，最後是 ✕。
private struct ComboChip: View {
    let combo: HotkeyCombo
    let canDelete: Bool
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(combo.parts.enumerated()), id: \.offset) { item in
                KeyCap(label: item.element)
            }
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.borderless)
            .disabled(!canDelete)
            .help(canDelete ? "移除這組快捷鍵" : "至少要保留一組快捷鍵")
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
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
