import SwiftUI
import VoicecribeCore

/// 第一次啟動的引導：麥克風 → 輔助使用 → 🌐 鍵設定 → 試試看。
struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsModel
    @State private var tryText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("設定 Voicecribe")
                        .font(.largeTitle.weight(.bold))
                    Text("完成以下步驟後，就能在任何 App 裡用說的打字。")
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

                StepCard(
                    number: 3,
                    title: "調整 🌐（Fn）鍵",
                    detail: "到「系統設定 › 鍵盤」把「按下 🌐 鍵時」設為「不執行任何動作」，避免按 Fn 時切換輸入法或叫出表情符號。若不想用 Fn，也可以在設定裡改用右 Option 或右 Command。",
                    done: nil
                ) {
                    Button("開啟鍵盤設定") { PermissionsModel.openKeyboardSettings() }
                }

                StepCard(
                    number: 4,
                    title: "試試看",
                    detail: "點一下下面的輸入框，按一下 \(state.settings.primaryHotkeyName) 開始說話，再按一下結束。",
                    done: !tryText.isEmpty ? true : nil
                ) {
                    EmptyView()
                }
                TextEditor(text: $tryText)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 90)
                    .background(
                        RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                            .fill(Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.3))
                    )
                    .padding(.leading, 44)

                HStack {
                    Spacer()
                    Button("完成") {
                        withAnimation(Motion.standard) {
                            state.settings.onboardingCompleted = true
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                    .disabled(!permissions.allGranted)
                }
                if !permissions.allGranted {
                    Text("完成步驟 1、2 後才能繼續。若已授權但沒有更新，請重新啟動 Voicecribe。")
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
