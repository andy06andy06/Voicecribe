import SwiftUI
import VoicecribeCore

/// 第一次啟動的引導：允許麥克風和「輔助使用」，再到「服務」設定轉寫伺服器（或直接完成）。
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsModel
    /// 「前往服務設定」：結束引導後打開設定的「服務」分頁。
    var openServiceSettings: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("設定 Voicecribe")
                        .font(.largeTitle.weight(.bold))
                    Text("允許以下權限後，就能在任何 App 裡用說的打字。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                StepCard(
                    number: 1,
                    title: "允許使用麥克風",
                    detail: "用來錄下你說的話。",
                    done: permissions.microphone == .authorized
                ) {
                    Button("允許麥克風") { permissions.requestMicrophone() }
                }

                StepCard(
                    number: 2,
                    title: "允許「輔助使用」",
                    detail: "用來偵測全域快捷鍵，並把文字輸入到目前的 App。在系統設定的清單中打開 Voicecribe 即可。",
                    done: permissions.accessibility
                ) {
                    Button("開啟系統設定") { permissions.requestAccessibility() }
                }

                HStack(spacing: 10) {
                    Spacer()
                    Button("完成") { finish() }
                        .controlSize(.large)
                    Button("前往服務設定") {
                        finish()
                        openServiceSettings()
                    }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                }
                .disabled(!permissions.allGranted)
                if !permissions.allGranted {
                    Text("允許麥克風和「輔助使用」後才能繼續。若已授權但沒有更新，請重新啟動 Voicecribe。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .transition(.opacity)
                }
            }
            .animation(Motion.standard, value: permissions.allGranted)
            .padding(.horizontal, Metrics.pageHorizontalPadding)
            .padding(.vertical, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    private func finish() {
        withAnimation(Motion.standard) {
            state.settings.onboardingCompleted = true
        }
    }
}

private struct StepCard<Action: View>: View {
    var number: Int
    var title: String
    var detail: String
    /// nil 代表沒有可偵測的完成狀態。
    var done: Bool?
    @ViewBuilder var action: () -> Action

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(done == true ? Color.green : Color.accentColor.opacity(0.15))
                    .frame(width: 30, height: 30)
                if done == true {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(Motion.pop)
                } else {
                    Text("\(number)")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .transition(.opacity)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if done != true {
                    action()
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 0)
        }
        .animation(Motion.standard, value: done)
    }
}
