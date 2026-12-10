import SwiftUI
import VoicecribeCore

enum SidebarItem: String, CaseIterable, Identifiable {
    case home, history, dictionary, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "首頁"
        case .history: return "歷史紀錄"
        case .dictionary: return "字典"
        case .settings: return "設定"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .history: return "clock.arrow.circlepath"
        case .dictionary: return "character.book.closed"
        case .settings: return "gearshape"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsModel
    @State private var selection: SidebarItem? = .home

    var body: some View {
        Group {
            if !state.settings.onboardingCompleted {
                OnboardingView()
            } else {
                NavigationSplitView {
                    List(SidebarItem.allCases, selection: $selection) { item in
                        Label(item.title, systemImage: item.icon)
                            .tag(item)
                    }
                    .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
                    .safeAreaInset(edge: .bottom) {
                        if !permissions.allGranted {
                            PermissionWarning()
                                .padding(12)
                        }
                    }
                } detail: {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .onAppear { permissions.startPolling() }
        .onDisappear { permissions.stopPolling() }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .home {
        case .home: HomeView()
        case .history: HistoryView()
        case .dictionary: DictionaryView()
        case .settings: SettingsView()
        }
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

// MARK: - 共用格式化

enum Formatters {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) 秒" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) 分鐘" }
        let hours = Double(total) / 3600
        return String(format: "%.1f 小時", hours)
    }

    static func number(_ value: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }

    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.doesRelativeDateFormatting = true
        return f
    }()
}
