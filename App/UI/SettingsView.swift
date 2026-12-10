import AppKit
import ServiceManagement
import SwiftUI
import VoicecribeCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, services, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "一般"
        case .services: return "服務"
        case .about: return "關於"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .services: return "server.rack"
        case .about: return "info.circle"
        }
    }
}

/// 設定：從側欄左下角的齒輪開啟的彈出視窗。左邊分頁，右邊捲動內容。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tab: SettingsTab = .general

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("設定")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                ForEach(SettingsTab.allCases) { item in
                    Button {
                        tab = item
                    } label: {
                        Label(item.title, systemImage: item.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(tab == item ? Color.primary.opacity(0.08) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(14)
            .frame(width: 170)
            .background(Color.primary.opacity(0.03))

            Divider()

            ZStack(alignment: .topTrailing) {
                Group {
                    switch tab {
                    case .general: GeneralSettingsPane()
                    case .services: ServicesSettingsPane()
                    case .about: AboutSettingsPane()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("關閉")
                .padding(12)
            }
        }
        .frame(width: 780, height: 580)
    }
}

// MARK: - 共用版面

/// 設定區塊：標題加一張卡片。
private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.035))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.07)))
            )
        }
    }
}

/// 一列設定：左邊標題與說明，右邊控制項。
private struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    var showDivider = true
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            if showDivider {
                Divider().padding(.leading, 14)
            }
        }
    }
}

private struct SettingsPane<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(title)
                    .font(.system(size: 24, weight: .bold))
                content
            }
            .padding(.horizontal, 26)
            .padding(.top, 22)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 一般

private struct GeneralSettingsPane: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var permissions: PermissionsModel
    @State private var devices: [AudioInputDevice] = []

    private var usesFn: Bool {
        state.settings.dictationHotkeys.contains { $0.modifiers.contains(.fn) }
    }

    var body: some View {
        SettingsPane(title: "一般") {
            SettingsSection(title: "快捷鍵") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("口述")
                            Text("按一下開始錄音，再按一下結束並轉寫。錄音或轉寫中按 Esc 可取消。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    HotkeyRecorderView(combos: $state.settings.dictationHotkeys)
                    if usesFn {
                        HStack(alignment: .top) {
                            Text("使用 Fn 時，請到「系統設定 › 鍵盤」把「按下 🌐 鍵時」設為「不執行任何動作」，避免和輸入法切換衝突。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("開啟鍵盤設定") { PermissionsModel.openKeyboardSettings() }
                                .controlSize(.small)
                        }
                    }
                }
                .padding(14)
            }

            SettingsSection(title: "語言") {
                SettingsRow(title: "語音語言", detail: "選「自動偵測」時由語音轉文字模型判斷。") {
                    Picker("", selection: $state.settings.language) {
                        ForEach(TranscriptionLanguage.allCases, id: \.self) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                SettingsRow(title: "中文輸出繁體", detail: "潤飾時中文一律使用繁體中文與台灣用語。", showDivider: false) {
                    Toggle("", isOn: $state.settings.preferTraditionalChinese)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            SettingsSection(title: "音訊") {
                SettingsRow(title: "麥克風") {
                    Picker("", selection: $state.settings.microphoneDeviceUID) {
                        Text("系統預設").tag(String?.none)
                        ForEach(devices) { device in
                            Text(device.name).tag(String?.some(device.uid))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                SettingsRow(title: "互動聲音", detail: "開始與結束錄音時播放提示音。") {
                    Toggle("", isOn: $state.settings.interactionSounds)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingsRow(title: "語音輸入時靜音", detail: "錄音時把系統輸出靜音，結束後恢復。") {
                    Toggle("", isOn: $state.settings.muteWhileDictating)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingsRow(title: "單次錄音上限", showDivider: false) {
                    Stepper(value: $state.settings.maxRecordingSeconds, in: 30...900, step: 30) {
                        Text(Formatters.duration(state.settings.maxRecordingSeconds))
                            .monospacedDigit()
                    }
                }
            }

            SettingsSection(title: "一般") {
                SettingsRow(title: "外觀") {
                    Picker("", selection: $state.settings.appearance) {
                        ForEach(AppearanceMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
                SettingsRow(
                    title: "登入時啟動",
                    detail: state.settings.launchAtLogin && state.launchAtLoginStatus == .requiresApproval
                        ? "請到「系統設定 › 一般 › 登入項目」允許 Voicecribe。"
                        : nil
                ) {
                    Toggle("", isOn: $state.settings.launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingsRow(title: "在 Dock 中顯示", detail: "關閉時只在選單列顯示，開啟主視窗時才暫時出現在 Dock。") {
                    Toggle("", isOn: $state.settings.showInDock)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingsRow(title: "還原剪貼簿", detail: "插入文字後把剪貼簿恢復成原本的內容。") {
                    Toggle("", isOn: $state.settings.restoreClipboard)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingsRow(title: "打字速度", detail: "用來估算首頁的「節省時間」。", showDivider: false) {
                    Stepper(value: $state.settings.typingWPM, in: 10...150, step: 5) {
                        Text("\(Int(state.settings.typingWPM)) 字/分")
                            .monospacedDigit()
                    }
                }
            }

            SettingsSection(title: "權限") {
                SettingsRow(title: "麥克風") {
                    PermissionStatus(
                        granted: permissions.microphone == .authorized,
                        action: { permissions.requestMicrophone() }
                    )
                }
                SettingsRow(title: "輔助使用", detail: "全域快捷鍵與輸入文字需要這個權限。", showDivider: false) {
                    PermissionStatus(
                        granted: permissions.accessibility,
                        action: { permissions.requestAccessibility() }
                    )
                }
            }

            if let error = state.lastError {
                SettingsSection(title: "最近的錯誤") {
                    HStack(alignment: .top) {
                        Text(error)
                            .font(.caption)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("清除") { state.lastError = nil }
                            .controlSize(.small)
                    }
                    .padding(14)
                }
            }
        }
        .onAppear { devices = AudioDevices.inputDevices() }
    }
}

private struct PermissionStatus: View {
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? Color.green : Color.red)
            if granted {
                Text("已授權")
                    .foregroundStyle(.secondary)
            } else {
                Button("前往授權", action: action)
                    .controlSize(.small)
            }
        }
    }
}

/// 引導頁也會用到的權限列。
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

// MARK: - 服務

private struct ServicesSettingsPane: View {
    @EnvironmentObject var state: AppState
    @State private var sttTesting = false
    @State private var sttResult: String?
    @State private var llmTesting = false
    @State private var llmResult: String?

    var body: some View {
        SettingsPane(title: "服務") {
            Text("Voicecribe 在本機或區域網路的伺服器上執行語音轉文字與潤飾，資料不會送到雲端。")
                .foregroundStyle(.secondary)

            SettingsSection(title: "語音轉文字（Cohere Transcribe）") {
                SettingsRow(title: "使用 Mock 轉寫", detail: "伺服器還沒架好時，用範例文字測試整個流程。") {
                    Toggle("", isOn: $state.settings.sttUseMock)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Group {
                    SettingsRow(title: "伺服器位址", detail: "vLLM 的 OpenAI 相容 API，例如 http://localhost:8000。") {
                        TextField("", text: $state.settings.sttEndpoint, prompt: Text("http://localhost:8000"))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                    }
                    SettingsRow(title: "模型名稱", detail: "和 vllm serve 啟動時的模型名稱相同。") {
                        TextField("", text: $state.settings.sttModel, prompt: Text("CohereLabs/cohere-transcribe-03-2026"))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                    }
                    SettingsRow(title: "API Key", detail: "選填。伺服器有設定 --api-key 時才需要。") {
                        SecureField("", text: $state.settings.sttAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                    }
                    SettingsRow(title: "送出字典詞彙", detail: "把字典詞彙當作 prompt 一起送出。模型不支援時請關閉。") {
                        Toggle("", isOn: $state.settings.sttSendDictionaryPrompt)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }
                .disabled(state.settings.sttUseMock)
                TestRow(
                    label: "測試連線",
                    detail: "送出一秒靜音，確認伺服器有回應。",
                    testing: sttTesting,
                    result: sttResult,
                    action: testSTT
                )
            }

            SettingsSection(title: "AI 潤飾（本地 LLM，OpenAI 相容 API）") {
                SettingsRow(title: "啟用 AI 潤飾", detail: "去除贅字、處理改口、自動條列、依 App 調整語氣。") {
                    Toggle("", isOn: $state.settings.polishEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Group {
                    SettingsRow(title: "API 位址") {
                        TextField("", text: $state.settings.llmBaseURL, prompt: Text("http://localhost:11434/v1"))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                    }
                    SettingsRow(title: "模型名稱") {
                        TextField("", text: $state.settings.llmModel, prompt: Text("qwen2.5:7b-instruct"))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                    }
                    SettingsRow(title: "API Key", detail: "選填。") {
                        SecureField("", text: $state.settings.llmAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                    }
                    SettingsRow(title: "逾時", detail: "超過時間就插入原始轉寫。") {
                        Stepper(value: $state.settings.llmTimeoutSeconds, in: 2...60, step: 1) {
                            Text("\(Int(state.settings.llmTimeoutSeconds)) 秒")
                                .monospacedDigit()
                        }
                    }
                }
                .disabled(!state.settings.polishEnabled)
                TestRow(
                    label: "測試潤飾",
                    detail: "用一段含贅字和改口的範例句子測試。",
                    testing: llmTesting,
                    result: llmResult,
                    action: testPolish
                )
                .disabled(!state.settings.polishEnabled)
            }
        }
    }

    private func testSTT() {
        sttTesting = true
        sttResult = nil
        let settings = state.settings
        let provider = AppCoordinator.makeSTT(settings)
        let silence = AudioPayload(samples: [Float](repeating: 0, count: 16_000), sampleRate: 16_000)
        let request = TranscriptionRequest(audio: silence, language: settings.language, hints: state.dictionaryTerms)
        Task {
            do {
                let text = try await provider.transcribe(request)
                let prefix = settings.sttUseMock ? "✅ Mock 模式正常" : "✅ 伺服器有回應"
                sttResult = text.isEmpty ? "\(prefix)（靜音沒有轉出文字）" : "\(prefix)：\(text)"
            } catch {
                sttResult = "❌ \(error.localizedDescription)"
            }
            sttTesting = false
        }
    }

    private func testPolish() {
        llmTesting = true
        llmResult = nil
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
                llmResult = "✅ \(output)"
            } catch {
                llmResult = "❌ \(error.localizedDescription)"
            }
            llmTesting = false
        }
    }
}

private struct TestRow: View {
    let label: String
    let detail: String
    let testing: Bool
    let result: String?
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if testing {
                    ProgressView().controlSize(.small)
                }
                Button(testing ? "測試中…" : label, action: action)
                    .disabled(testing)
            }
            if let result {
                Text(result)
                    .font(.caption)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - 關於

private struct AboutSettingsPane: View {
    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short)（\(build)）"
    }

    private var dataFolder: URL { AppPaths.supportDirectory() }

    var body: some View {
        SettingsPane(title: "關於") {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Voicecribe")
                        .font(.title2.weight(.semibold))
                    Text("版本 \(version)")
                        .foregroundStyle(.secondary)
                }
            }

            SettingsSection(title: "資料") {
                SettingsRow(title: "資料夾", detail: dataFolder.path, showDivider: false) {
                    Button("在 Finder 中顯示") {
                        NSWorkspace.shared.activateFileViewerSelecting([dataFolder])
                    }
                }
            }

            Text("設定、歷史紀錄與字典都以 JSON 檔存在這個資料夾。錄音不會存檔。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
