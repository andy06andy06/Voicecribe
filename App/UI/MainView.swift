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
    @Environment(\.coordinator) private var coordinator
    @State private var selection: SidebarItem = .home
    @State private var showSettings = false

    var body: some View {
        Group {
            if !state.settings.onboardingCompleted {
                OnboardingView()
            } else {
                HStack(spacing: 0) {
                    Sidebar(selection: $selection, showSettings: $showSettings)
                        .frame(width: 210)
                    detail
                        .padding(.top, 24) // 標題列的高度
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(state)
                .environmentObject(permissions)
                .environment(\.coordinator, coordinator)
        }
        .onAppear { permissions.startPolling() }
        .onDisappear { permissions.stopPolling() }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .bold))
                Text("Voicecribe")
                    .font(.system(size: 19, weight: .bold))
            }
            .padding(.horizontal, 12)
            .padding(.top, 40)
            .padding(.bottom, 14)

            ForEach(SidebarItem.allCases) { item in
                SidebarButton(item: item, isSelected: selection == item) {
                    selection = item
                }
            }

            Spacer()

            if !permissions.allGranted {
                PermissionWarning()
                    .padding(.bottom, 8)
            }

            HStack(spacing: 14) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("設定")
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.04))
    }
}

private struct SidebarButton: View {
    let item: SidebarItem
    let isSelected: Bool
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
            .font(.system(size: 14))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(isSelected ? 0.1 : (hovering ? 0.05 : 0)))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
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
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.1)))
    }
}

/// 灰色圓角卡片（首頁、歷史紀錄、字典共用）。
struct CardBackground: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.primary.opacity(0.06))
            )
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardBackground(padding: padding))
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
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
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
