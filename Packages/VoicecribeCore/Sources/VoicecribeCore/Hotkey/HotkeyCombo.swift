import Foundation

/// 可以當作快捷鍵一部分的修飾鍵（左右分開）。
public enum ModifierKey: String, Codable, CaseIterable, Hashable, Sendable {
    case fn
    case leftControl, rightControl
    case leftOption, rightOption
    case leftShift, rightShift
    case leftCommand, rightCommand

    /// macOS 虛擬按鍵碼（Carbon kVK_*）。
    public var keyCode: Int {
        switch self {
        case .fn: return 0x3F
        case .leftControl: return 0x3B
        case .rightControl: return 0x3E
        case .leftOption: return 0x3A
        case .rightOption: return 0x3D
        case .leftShift: return 0x38
        case .rightShift: return 0x3C
        case .leftCommand: return 0x37
        case .rightCommand: return 0x36
        }
    }

    /// CGEventFlags 裡區分左右鍵的 device-dependent bit（IOKit NX_DEVICE*KEYMASK）；Fn 用 maskSecondaryFn。
    public var flagBit: UInt64 {
        switch self {
        case .fn: return 0x0080_0000
        case .leftControl: return 0x0000_0001
        case .rightControl: return 0x0000_2000
        case .leftShift: return 0x0000_0002
        case .rightShift: return 0x0000_0004
        case .leftCommand: return 0x0000_0008
        case .rightCommand: return 0x0000_0010
        case .leftOption: return 0x0000_0020
        case .rightOption: return 0x0000_0040
        }
    }

    public var displayName: String {
        switch self {
        case .fn: return "Fn"
        case .leftControl: return "Left Control"
        case .rightControl: return "Right Control"
        case .leftOption: return "Left Option"
        case .rightOption: return "Right Option"
        case .leftShift: return "Left Shift"
        case .rightShift: return "Right Shift"
        case .leftCommand: return "Left Command"
        case .rightCommand: return "Right Command"
        }
    }

    /// 顯示順序：Fn、Control、Option、Shift、Command。
    var sortOrder: Int {
        ModifierKey.allCases.firstIndex(of: self) ?? 0
    }

    public static func from(keyCode: Int) -> ModifierKey? {
        allCases.first { $0.keyCode == keyCode }
    }

    /// 從 CGEventFlags 的 rawValue 算出目前按住了哪些修飾鍵。
    public static func held(fromFlags flags: UInt64) -> Set<ModifierKey> {
        Set(allCases.filter { flags & $0.flagBit != 0 })
    }
}

/// 一組快捷鍵：只有修飾鍵（例如 Fn、Fn + Left Shift），或修飾鍵加一個一般鍵（例如 ⌃⌥D、F13）。
public struct HotkeyCombo: Codable, Hashable, Sendable {
    public var modifiers: Set<ModifierKey>
    public var keyCode: Int?
    /// 一般鍵的顯示文字（例如「D」「Space」「F13」）。
    public var keyLabel: String?

    public init(modifiers: Set<ModifierKey>, keyCode: Int? = nil, keyLabel: String? = nil) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.keyLabel = keyLabel
    }

    public static let fn = HotkeyCombo(modifiers: [.fn])

    public var isModifierOnly: Bool { keyCode == nil }

    /// 顯示用的按鍵清單，例如 ["Fn", "Left Shift"]。
    public var parts: [String] {
        var result = modifiers.sorted { $0.sortOrder < $1.sortOrder }.map(\.displayName)
        if keyCode != nil { result.append(keyLabel ?? "Key \(keyCode!)") }
        return result
    }

    public var displayName: String { parts.joined(separator: " + ") }

    /// F1–F20 的按鍵碼；只有這些鍵可以不搭配修飾鍵單獨當快捷鍵。
    public static let functionKeyCodes: Set<Int> = [
        0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, // F1–F10
        0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A  // F11–F20
    ]

    /// 是否適合當快捷鍵：不能是空的，也不能是沒有修飾鍵的一般字母或數字（會讓那個鍵無法打字）。
    public var isAcceptable: Bool {
        if let keyCode {
            return !modifiers.isEmpty || Self.functionKeyCodes.contains(keyCode)
        }
        return !modifiers.isEmpty
    }
}

/// 快捷鍵比對的狀態機（純邏輯，方便測試）。
///
/// - 只有修飾鍵的組合：所有修飾鍵都放開時，如果這次按過的修飾鍵剛好等於組合、中間沒有按其他鍵、
///   而且按住時間不超過 `maxTapDuration`，就觸發。所以 Fn 單按會觸發，Fn+F1、Fn+方向鍵不會。
/// - 有一般鍵的組合：按下那個鍵時，如果按住的修飾鍵完全相同，就觸發，並吃掉這個按鍵事件。
public struct HotkeyMatcher: Sendable {
    public enum Action: Equatable, Sendable {
        case none
        /// 觸發聽寫，事件照常傳給前景 App。
        case trigger
        /// 觸發聽寫，並吃掉這個事件。
        case triggerAndConsume
        /// 不觸發，但吃掉這個事件（已觸發的快捷鍵的按鍵重複或放開）。
        case consume
    }

    public var combos: [HotkeyCombo]
    public var maxTapDuration: TimeInterval

    private var held: Set<ModifierKey> = []
    private var peak: Set<ModifierKey> = []
    private var pressStart: TimeInterval = 0
    private var otherKeyUsed = false
    private var consumedKeyCodes: Set<Int> = []

    public init(combos: [HotkeyCombo] = [.fn], maxTapDuration: TimeInterval = 1.0) {
        self.combos = combos
        self.maxTapDuration = maxTapDuration
    }

    /// 按住修飾鍵時用了滑鼠（例如 ⌘ + 點連結）：這次按壓不算「單按一下」。
    public mutating func noteOtherInput() {
        if !held.isEmpty { otherKeyUsed = true }
    }

    /// 重新開始比對。`newHeld` 是現在還按著的修飾鍵：放開它們是上一次按壓的尾巴，不會觸發。
    public mutating func reset(held newHeld: Set<ModifierKey> = []) {
        held = newHeld
        peak = []
        otherKeyUsed = !newHeld.isEmpty
        consumedKeyCodes = []
    }

    /// 修飾鍵狀態改變。`newHeld` 是改變後按住的修飾鍵。
    public mutating func handleFlagsChanged(held newHeld: Set<ModifierKey>, time: TimeInterval) -> Action {
        defer { held = newHeld }

        if held.isEmpty && !newHeld.isEmpty {
            // 新的一次按壓開始
            pressStart = time
            peak = newHeld
            otherKeyUsed = false
            return .none
        }

        if !newHeld.isEmpty {
            peak.formUnion(newHeld)
            return .none
        }

        // 全部放開
        guard !held.isEmpty else { return .none }
        let pressed = peak
        peak = []
        let duration = time - pressStart
        if !otherKeyUsed && duration <= maxTapDuration &&
            combos.contains(where: { $0.isModifierOnly && $0.modifiers == pressed }) {
            return .trigger
        }
        return .none
    }

    public mutating func handleKeyDown(keyCode: Int, isRepeat: Bool) -> Action {
        if consumedKeyCodes.contains(keyCode) {
            return .consume
        }
        if !isRepeat, combos.contains(where: { $0.keyCode == keyCode && $0.modifiers == held }) {
            consumedKeyCodes.insert(keyCode)
            otherKeyUsed = true
            return .triggerAndConsume
        }
        if !held.isEmpty { otherKeyUsed = true }
        return .none
    }

    public mutating func handleKeyUp(keyCode: Int) -> Action {
        if consumedKeyCodes.remove(keyCode) != nil {
            return .consume
        }
        return .none
    }
}
