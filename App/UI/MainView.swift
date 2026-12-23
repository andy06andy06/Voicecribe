import AppKit
import SwiftUI
import VoicecribeCore

enum SidebarItem: String, CaseIterable, Identifiable {
    case home, history, dictionary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "首頁"
        case .history: return "歷史紀錄"
        case .dictionary: return "字典"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .history: return "clock.arrow.circlepath"
        case .dictionary: return "book.closed"
        }
    }
}

/// 主視窗：左側自訂側欄（首頁、歷史紀錄、字典，左下角齒輪開啟設定），右側內容。
struct MainView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsModel
    @EnvironmentObject var updater: AutoUpdater
    @Environment(\.coordinator) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var selection: SidebarItem = .home
    @State private var showSettings = false
    /// 設定打開時先顯示的分頁（引導畫面的「前往服務設定」會直接開到「服務」）。
    @State private var settingsTab: SettingsTab = .general
    /// 開場動畫（AppDelegate 在打開主視窗時觸發）。
    @EnvironmentObject var launchSplash: LaunchSplashTrigger
    /// 選單的「設定…」（⌘,）。
    @EnvironmentObject var settingsRequest: SettingsRequest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 主視窗目前的大小，用來決定設定視窗的大小（不要比主視窗還大）。
    @State private var windowSize: CGSize = .zero

    var body: some View {
        // 用最外層的 GeometryReader 量視窗本身的大小：它的大小只由視窗決定，不會被裡面的內容撐大。
        // 之前在內容裡量寬度，內容比視窗寬時量到的也是內容的寬度，版面就一直停在寬版，多出來的部分被置中裁掉。
        GeometryReader { proxy in
            let detailWidth = max(0, proxy.size.width - Metrics.sidebarWidth)
            Group {
                if !state.settings.onboardingCompleted {
                    OnboardingView(openServiceSettings: {
                        settingsTab = .services
                        showSettings = true
                    })
                        .transition(.opacity)
                } else {
                    HStack(spacing: 0) {
                        Sidebar(selection: $selection, showSettings: $showSettings)
                            .frame(width: Metrics.sidebarWidth)
                        // 換頁時內容直接切換，不做動畫。
                        // 內容區固定為「視窗寬度 − 側欄」：裡面就算有東西太寬，也只會在這裡被裁掉，不會把側欄擠出視窗。
                        detail
                            .environment(\.pageWidth, detailWidth)
                            .padding(.top, 24) // 標題列的高度
                            .frame(width: detailWidth, alignment: .topLeading)
                            .frame(maxHeight: .infinity, alignment: .topLeading)
                            .clipped()
                    }
                    .ignoresSafeArea(.container, edges: .top)
                    .transition(.opacity)
                }
            }
            .onAppear { windowSize = proxy.size }
            .onChange(of: proxy.size) { _, newValue in windowSize = newValue }
        }
        // 聚焦式背景：中間（內容區）最深，往四周慢慢變淺。整個主視窗（首頁、歷史紀錄、字典）共用。
        .background(
            Palette(scheme: colorScheme)
                .focusBackground(center: UnitPoint(x: 0.58, y: 0.45))
                .ignoresSafeArea()
        )
        .animation(Motion.standard, value: state.settings.onboardingCompleted)
        .frame(minWidth: Metrics.windowMinSize.width, minHeight: Metrics.windowMinSize.height)
        // 新版下載好之後，右下角顯示「立即更新」小卡片。
        .overlay(alignment: .bottomTrailing) {
            if showsUpdateCard {
                UpdateReadyCard()
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: showsUpdateCard)
        .overlay {
            if let id = launchSplash.playID, !reduceMotion {
                // 每次觸發換一個 id，動畫從頭開始
                LaunchSplashView { launchSplash.finish(id) }
                    .id(id)
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: { settingsTab = .general }) {
            SettingsView(availableSize: windowSize, initialTab: settingsTab)
                .environmentObject(state)
                .environmentObject(permissions)
                .environmentObject(updater)
                .environment(\.coordinator, coordinator)
        }
        .onAppear {
            permissions.startPolling()
            openRequestedSettings()
        }
        .onDisappear { permissions.stopPolling() }
        .onChange(of: settingsRequest.pending) { _, _ in openRequestedSettings() }
        .onChange(of: launchSplash.playID) { _, _ in openRequestedSettings() }
    }

    /// 處理「設定…」：開場動畫播完後打開設定；還在引導畫面時不打開。
    private func openRequestedSettings() {
        guard settingsRequest.pending else { return }
        guard launchSplash.playID == nil || reduceMotion else { return }
        settingsRequest.pending = false
        guard state.settings.onboardingCompleted, !showSettings else { return }
        settingsTab = .general
        showSettings = true
    }

    private var showsUpdateCard: Bool {
        state.settings.onboardingCompleted && (updater.phase == .ready || updater.phase == .installing)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .home: HomeView()
        case .history: HistoryView()
        case .dictionary: DictionaryView()
        }
    }
}

private struct Sidebar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsModel
    @Binding var selection: SidebarItem
    @Binding var showSettings: Bool
    @Namespace private var selectionHighlight
    @Environment(\.colorScheme) private var colorScheme

    private var palette: Palette { Palette(scheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                // App 圖示去掉深色底之後的主體（四條音波＋三條文字線）
                AppGlyph()
                    .frame(width: 30, height: 22)
                    .accessibilityHidden(true)
                Text("Voicecribe")
                    .font(.system(size: 19, weight: .bold))
            }
            .padding(.horizontal, 10)
            .padding(.top, 46) // 讓出紅黃綠燈的位置（側欄從視窗最上緣開始）
            .padding(.bottom, 14)

            ForEach(SidebarItem.allCases) { item in
                SidebarButton(item: item, isSelected: selection == item, highlight: selectionHighlight) {
                    selection = item
                }
            }

            Spacer()

            if !permissions.allGranted {
                PermissionWarning()
                    .padding(.bottom, 8)
                    .transition(Motion.reveal)
            }

            HStack(spacing: 14) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(HoverIconButtonStyle())
                .help("設定")
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 側欄貼齊視窗的上、左、下緣：左邊兩個角由視窗本身的圓角裁切，只有右邊兩個角是側欄自己的圓角。
        // 這樣紅黃綠燈落在側欄裡面，不會壓到側欄的邊框。
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 16,
                topTrailingRadius: 16,
                style: .continuous
            )
            .fill(palette.sidebar)
            .overlay(
                // 邊框只要右邊那一側：上、左、下三邊往外推 1 點，落在視窗外面被裁掉
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 16,
                    topTrailingRadius: 16,
                    style: .continuous
                )
                .strokeBorder(palette.sidebarBorder)
                .padding(EdgeInsets(top: -1, leading: -1, bottom: -1, trailing: 0))
            )
            .ignoresSafeArea()
        )
        .animation(Motion.standard, value: permissions.allGranted)
    }
}

/// 側欄項目。選取的背景用 matchedGeometryEffect，換頁時會滑到新的項目（只有這個背景有動畫，頁面本身沒有）。
private struct SidebarButton: View {
    let item: SidebarItem
    let isSelected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .frame(width: 18)
                Text(item.title)
                Spacer()
            }
            .font(.system(size: 14, weight: isSelected ? .medium : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                ZStack {
                    if hovering && !isSelected {
                        RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                            .transition(.opacity)
                    }
                    if isSelected {
                        RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                            .fill(Color.primary.opacity(0.1))
                            .matchedGeometryEffect(id: "sidebar-selection", in: highlight)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.quick, value: isSelected)
    }
}

/// 只有圖示的按鈕：平常是次要顏色，滑鼠移上去時出現淡淡的圓角背景。
struct HoverIconButtonStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        HoverIconButtonBody(configuration: configuration)
    }
}

private struct HoverIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(hovering ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
            .background(
                RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.07 : 0)))
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
    }
}

private struct PermissionWarning: View {
    @EnvironmentObject var permissions: PermissionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("權限未完成", systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            if permissions.microphone != .authorized {
                Button("允許麥克風") { permissions.requestMicrophone() }
                    .buttonStyle(.link)
            }
            if !permissions.accessibility {
                Button("允許輔助使用") { permissions.requestAccessibility() }
                    .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                .fill(Color.orange.opacity(0.1))
        )
        .animation(Motion.standard, value: permissions.microphone == .authorized)
        .animation(Motion.standard, value: permissions.accessibility)
    }
}

/// 灰色圓角卡片（首頁、歷史紀錄、字典共用）。卡片本身不能按，所以沒有滑鼠移入的效果。
struct CardBackground: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .fill(Color.primary.opacity(Metrics.cardFill))
            )
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardBackground(padding: padding))
    }
}

// MARK: - 共用的尺寸與動畫

/// 圓角、底色等共用數值，讓各頁面的卡片與元件一致。
enum Metrics {
    /// 卡片、設定區塊、歷史紀錄群組。
    static let cardRadius: CGFloat = 12
    /// 按鈕、側欄項目、字典詞彙等小元件。
    static let controlRadius: CGFloat = 8
    static let cardFill: Double = 0.06
    static let hairline: Double = 0.08
    /// 浮動膠囊外圍留給陰影的空間。
    static let overlayInset: CGFloat = 10
    static let sidebarWidth: CGFloat = 200
    /// 各頁內容的最大寬度；視窗再寬時置中，避免一行文字拉得太長。
    static let pageMaxWidth: CGFloat = 1040
    static let pageHorizontalPadding: CGFloat = 28
    static let pageVerticalPadding: CGFloat = 24
    /// 首頁維持「左邊統計＋右邊快捷鍵欄」所需的最小內容寬度。
    static let homeWideContentWidth: CGFloat = 640
    /// 主視窗的最小尺寸（AppKit 視窗與 SwiftUI 內容用同一組數字，避免內容被裁掉）。
    /// 寬度剛好讓首頁維持兩欄版面，不再往下縮成上下排列。
    static let windowMinSize = CGSize(
        width: sidebarWidth + homeWideContentWidth + pageHorizontalPadding * 2,
        height: 500
    )
}

/// 主視窗內容區（視窗寬度扣掉側欄）的寬度，由 MainView 從視窗大小算出來往下傳。
/// 各頁用它決定版面，不要量自己的寬度：內容太寬時，量到的會是內容的寬度而不是視窗的寬度。
private struct PageWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var pageWidth: CGFloat {
        get { self[PageWidthKey.self] }
        set { self[PageWidthKey.self] = newValue }
    }
}

extension View {
    /// 主視窗各頁的內容區：左右留白、限制最大寬度，視窗很寬時置中。
    func pageContent() -> some View {
        padding(.horizontal, Metrics.pageHorizontalPadding)
            .padding(.vertical, Metrics.pageVerticalPadding)
            .frame(maxWidth: Metrics.pageMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    /// 量出這個 view 實際拿到的寬度，寬度改變時更新（用來做響應式版面）。
    func readWidth(_ width: Binding<CGFloat>) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width.wrappedValue = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, newValue in
                        width.wrappedValue = newValue
                    }
            }
        )
    }

    /// 量出這個 view 實際拿到的大小，大小改變時更新。
    func readSize(_ size: Binding<CGSize>) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { size.wrappedValue = proxy.size }
                    .onChange(of: proxy.size) { _, newValue in
                        size.wrappedValue = newValue
                    }
            }
        )
    }
}

extension Font {
    /// 主視窗各頁的大標題。
    static let pageTitle = Font.system(size: 28, weight: .bold)
}

/// 動畫統一用小幅度的 spring，接近 macOS 原生的感覺。
/// 系統設定開啟「減少動態效果」時，只保留淡入淡出，不做位移與縮放。
enum Motion {
    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// 一般的狀態切換、換頁、展開區塊（約 0.3 秒）。
    static var standard: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.3, bounce: 0.12)
    }

    /// 小元件：選取、按下、勾選（約 0.22 秒）。
    static var quick: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.22, bounce: 0.08)
    }

    /// 滑鼠移入移出。
    static let hover: Animation = .easeOut(duration: 0.15)

    /// 浮動膠囊出現與狀態切換（約 0.32 秒，稍微有一點回彈）。
    static var overlay: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.32, bounce: 0.15)
    }

    /// 浮動膠囊消失。
    static let overlayExit: Animation = .easeIn(duration: 0.2)

    /// 從稍微下方淡入。
    static var reveal: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6))
    }

    /// 從稍微縮小淡入。
    static var pop: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96))
    }
}

/// 鍵帽樣式，例如「Fn」「Left Shift」。
struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            )
    }
}

// MARK: - 共用格式化

enum Formatters {
    /// 例如「45 秒」「12 分鐘」「3 小時 27 分鐘」。
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) 秒" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) 分鐘" }
        return "\(minutes / 60) 小時 \(minutes % 60) 分鐘"
    }

    /// 例如「917」「20.8K」「1.2M」。
    static func compact(_ value: Int) -> String {
        switch value {
        case ..<1_000: return "\(value)"
        case ..<1_000_000: return String(format: "%.1fK", Double(value) / 1_000)
        default: return String(format: "%.1fM", Double(value) / 1_000_000)
        }
    }

    static func number(_ value: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }

    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "hh:mm a"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.doesRelativeDateFormatting = true
        return f
    }()

    static let fullDate: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d"
        return f
    }()
}
