import ServiceManagement
import SwiftUI
import VoicecribeCore

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsModel
    @Environment(\.coordinator) private var coordinator

    @State private var devices: [AudioInputDevice] = []
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section("快捷鍵") {
                Picker("觸發鍵", selection: $state.settings.hotkey) {
                    ForEach(HotkeyChoice.allCases, id: \.self) { key in
                        Text(key.displayName).tag(key)
                    }
                }
                Text("按一下開始錄音，再按一下結束並轉寫。錄音或轉寫中按 Esc 可取消。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if state.settings.hotkey == .fn {
                    HStack {
                        Text("請到「系統設定 › 鍵盤」把「按下 🌐 鍵時」設為「不執行任何動作」，避免和輸入法切換衝突。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("開啟鍵盤設定") { PermissionsModel.openKeyboardSettings() }
                    }
                }
            }

            Section("錄音") {
                Picker("麥克風", selection: $state.settings.microphoneDeviceUID) {
                    Text("系統預設").tag(String?.none)
                    ForEach(devices) { device in
                        Text(device.name).tag(String?.some(device.uid))
                    }
                }
                Stepper(value: $state.settings.maxRecordingSeconds, in: 30...900, step: 30) {
                    Text("單次錄音上限：\(Formatters.duration(state.settings.maxRecordingSeconds))")
                }
            }

            Section("語音轉文字（Transcribe 2）") {
                Toggle("使用 Mock 轉寫（API 串接前先用範例文字測試）", isOn: $state.settings.sttUseMock)
                TextField("伺服器位址", text: $state.settings.sttEndpoint, prompt: Text("http://localhost:8000"))
                    .disabled(state.settings.sttUseMock)
                Picker("語言", selection: $state.settings.language) {
                    ForEach(TranscriptionLanguage.allCases, id: \.self) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
            }

            Section("AI 潤飾（本地 LLM，OpenAI 相容 API）") {
                Toggle("啟用 AI 潤飾（去除贅字、處理改口、自動條列、依 App 調整語氣）", isOn: $state.settings.polishEnabled)
                Group {
                    TextField("API 位址", text: $state.settings.llmBaseURL, prompt: Text("http://localhost:11434/v1"))
                    TextField("模型名稱", text: $state.settings.llmModel, prompt: Text("qwen2.5:7b-instruct"))
                    SecureField("API Key（選填）", text: $state.settings.llmAPIKey)
                    Stepper(value: $state.settings.llmTimeoutSeconds, in: 2...60, step: 1) {
                        Text("逾時：\(Int(state.settings.llmTimeoutSeconds)) 秒（逾時會插入原始轉寫）")
                    }
                    Toggle("中文一律輸出繁體中文（台灣用語）", isOn: $state.settings.preferTraditionalChinese)
                    HStack {
                        Button(testing ? "測試中…" : "測試連線") { testPolish() }
                            .disabled(testing)
                        if let testResult {
                            Text(testResult)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(3)
                        }
                    }
                }
                .disabled(!state.settings.polishEnabled)
            }

            Section("一般") {
                Toggle("插入文字後還原原本的剪貼簿內容", isOn: $state.settings.restoreClipboard)
                Toggle("登入時自動啟動 Voicecribe", isOn: $state.settings.launchAtLogin)
                if state.settings.launchAtLogin && state.launchAtLoginStatus == .requiresApproval {
                    Text("請到「系統設定 › 一般 › 登入項目」允許 Voicecribe。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Stepper(value: $state.settings.typingWPM, in: 10...150, step: 5) {
                    Text("打字速度（用來估算節省時間）：\(Int(state.settings.typingWPM)) 字/分")
                }
            }

            Section("權限") {
                PermissionRow(
                    title: "麥克風",
                    granted: permissions.microphone == .authorized,
                    action: { permissions.requestMicrophone() }
                )
                PermissionRow(
                    title: "輔助使用（全域快捷鍵與輸入文字）",
                    granted: permissions.accessibility,
                    action: { permissions.requestAccessibility() }
                )
            }

            if let error = state.lastError {
                Section("最近的錯誤") {
                    HStack {
                        Text(error)
                            .font(.caption)
                            .textSelection(.enabled)
                        Spacer()
                        Button("清除") { state.lastError = nil }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { devices = AudioDevices.inputDevices() }
    }

    private func testPolish() {
        testing = true
        testResult = nil
        let polisher = AppCoordinator.makePolisher(state.settings)
        let context = PolishContext(
            dictionary: state.dictionaryTerms,
            language: state.settings.language,
            preferTraditionalChinese: state.settings.preferTraditionalChinese
        )
        let sample = "嗯，那個，明天的會議改到三點，不對，改到四點。"
        Task {
            do {
                let output = try await polisher.polish(sample, context: context)
                testResult = "✅ \(output)"
            } catch {
                testResult = "❌ \(error.localizedDescription)"
            }
            testing = false
        }
    }
}

struct PermissionRow: View {
    var title: String
    var granted: Bool
    var action: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? Color.green : Color.red)
            Text(title)
            Spacer()
            if !granted {
                Button("前往授權", action: action)
            }
        }
    }
}
