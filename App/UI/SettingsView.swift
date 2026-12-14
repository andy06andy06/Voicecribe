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
    /// 主視窗的大小。設定視窗是附在主視窗上的 sheet，比主視窗大的話會超出視窗邊緣。
    var availableSize: CGSize = .zero

    @Environment(\.dismiss) private var dismiss
    @State private var tab: SettingsTab = .general
    @Namespace private var tabHighlight

    private static let preferredSize = CGSize(width: 840, height: 640)
    private static let minimumSize = CGSize(width: 640, height: 440)

    /// 理想是 840 × 640；主視窗比較小時縮小，四周留一點邊。
    private var size: CGSize {
        guard availableSize.width > 0, availableSize.height > 0 else { return Self.preferredSize }
        return CGSize(
            width: min(Self.preferredSize.width, max(Self.minimumSize.width, availableSize.width - 60)),
            height: min(Self.preferredSize.height, max(Self.minimumSize.height, availableSize.height - 60))
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("設定")
                    .font(.system(size: 18, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                ForEach(SettingsTab.allCases) { item in
                    SettingsTabButton(tab: item, isSelected: tab == item, highlight: tabHighlight) {
                        tab = item
                    }
                }
                Spacer()
            }
            .padding(16)
            .frame(width: 190)
            .background(Color.primary.opacity(0.03))

            Divider()

            ZStack(alignment: .topTrailing) {
                // 換分頁時內容直接切換，不做動畫。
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
                }
                .buttonStyle(CloseCircleButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help("關閉")
                .padding(12)
            }
        }
        // 設定裡的內文一律 14 點（系統預設 13 點）
        .font(.system(size: SettingsFont.body))
        .frame(width: size.width, height: size.height)
    }
}

/// 設定頁的字級。
enum SettingsFont {
    /// 一般文字、每列的標題。
    static let body: CGFloat = 14
    /// 每列標題下面的說明。
    static let detail: CGFloat = 12
    /// 區塊標題（例如「快捷鍵」「音訊」）。
    static let section: CGFloat = 15
    /// 每頁最上面的大標題。
    static let pane: CGFloat = 26
    /// 下拉選單、文字欄位的寬度。右邊的控制項一律貼齊卡片右緣。
    static let controlWidth: CGFloat = 240
}

// MARK: - 共用版面

/// 設定左側的分頁按鈕。選取的背景會滑到新的分頁。
private struct SettingsTabButton: View {
    let tab: SettingsTab
    let isSelected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(tab.title, systemImage: tab.icon)
                .font(.system(size: SettingsFont.body))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background {
                    ZStack {
                        if hovering && !isSelected {
                            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                                .transition(.opacity)
                        }
                        if isSelected {
                            RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                                .matchedGeometryEffect(id: "settings-tab", in: highlight)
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

/// 右上角圓形的 ✕：滑鼠移上去時底色加深。
private struct CloseCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        CloseCircleButtonBody(configuration: configuration)
    }
}

private struct CloseCircleButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .background(
                Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.18 : (hovering ? 0.13 : 0.08)))
            )
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
    }
}

/// 設定區塊：標題加一張卡片。
private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: SettingsFont.section, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(Metrics.hairline))
                    )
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
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    if let detail {
                        Text(detail)
                            .font(.system(size: SettingsFont.detail))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(Motion.reveal)
                    }
                }
                .animation(Motion.standard, value: detail)
                Spacer(minLength: 12)
                // 視窗變窄時先讓說明文字換行，不要把右邊的控制項擠扁
                control
                    .layoutPriority(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            if showDivider {
                Divider().padding(.leading, 16)
            }
        }
    }
}

private struct SettingsPane<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text(title)
                    .font(.system(size: SettingsFont.pane, weight: .bold))
                    .padding(.trailing, 36) // 右上角的關閉按鈕
                content
            }
            .padding(.horizontal, 30)
            .padding(.top, 26)
            .padding(.bottom, 32)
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
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 20) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("口述")
                            Text("按下以開始和停止語音輸入。")
                                .font(.system(size: SettingsFont.detail))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        // 視窗變窄時先讓說明文字換行，快捷鍵欄維持固定寬度
                        HotkeyRecorderView(combos: $state.settings.dictationHotkeys)
                            .layoutPriority(1)
                    }
                    if usesFn {
                        FnHintStrip()
                            .transition(Motion.reveal)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .animation(Motion.standard, value: usesFn)
            }

            SettingsSection(title: "語言") {
                SettingsRow(title: "語音語言", detail: "選「自動偵測」時由語音轉文字模型判斷。") {
                    Picker("", selection: $state.settings.language) {
                        ForEach(TranscriptionLanguage.allCases, id: \.self) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    // macOS 的下拉選單不會撐滿外框，只用自己需要的寬度；固定成自然寬度後靠右，右緣才會對齊卡片
                    .fixedSize()
                    .frame(maxWidth: SettingsFont.controlWidth, alignment: .trailing)
                }
                SettingsRow(
                    title: "轉成繁體中文",
                    detail: "把轉錄結果的簡體字轉成繁體。",
                    showDivider: false
                ) {
                    Toggle("", isOn: $state.settings.convertToTraditional)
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
                    // macOS 的下拉選單不會撐滿外框，只用自己需要的寬度；固定成自然寬度後靠右，右緣才會對齊卡片
                    .fixedSize()
                    .frame(maxWidth: SettingsFont.controlWidth, alignment: .trailing)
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
                    AppearancePicker(selection: $state.settings.appearance)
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
                SettingsRow(title: "在 Dock 中顯示", detail: "在您的 Dock 中顯示 Voicecribe 以便快速訪問。") {
                    Toggle("", isOn: $state.settings.showInDock)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                SettingsRow(
                    title: "在選單列顯示",
                    detail: !state.settings.showInMenuBar && !state.settings.showInDock
                        ? "選單列和 Dock 都不顯示時，要打開視窗請從「應用程式」或 Spotlight 再開一次 Voicecribe。快捷鍵照常可用。"
                        : "在螢幕右上角的選單列顯示 Voicecribe 圖示。"
                ) {
                    Toggle("", isOn: $state.settings.showInMenuBar)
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
                            .font(.system(size: SettingsFont.detail))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 12)
                        Button("清除") { state.lastError = nil }
                    }
                    .padding(16)
                }
                .transition(Motion.reveal)
            }
        }
        .animation(Motion.standard, value: state.lastError)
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
                .contentTransition(.symbolEffect(.replace))
            if granted {
                Text("已授權")
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            } else {
                Button("前往授權", action: action)
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: granted)
    }
}

/// 使用 Fn 當快捷鍵時，快捷鍵卡片底部的一行提示。
private struct FnHintStrip: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("使用 Fn 需先關閉「按下 🌐 鍵」的功能。")
                .font(.system(size: SettingsFont.detail))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("開啟設定") { PermissionsModel.openKeyboardSettings() }
                .buttonStyle(.link)
                .font(.system(size: SettingsFont.detail, weight: .medium))
                .layoutPriority(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

/// 外觀：三個只有圖示的按鈕（跟隨系統／淺色／深色），選取的那個底色變灰。
private struct AppearancePicker: View {
    @Binding var selection: AppearanceMode

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                AppearanceButton(
                    mode: mode,
                    isSelected: selection == mode,
                    action: { selection = mode }
                )
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
        .animation(Motion.quick, value: selection)
    }
}

private struct AppearanceButton: View {
    let mode: AppearanceMode
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    private var icon: String {
        switch mode {
        case .system: return "display"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    private var label: String {
        switch mode {
        case .system: return "跟隨系統"
        case .light: return "淺色"
        case .dark: return "深色"
        }
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: 40, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(isSelected ? 0.16 : (hovering ? 0.06 : 0)))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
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
    /// 「進階設定」預設收合。
    @State private var advancedExpanded = false
    @State private var llmTesting = false
    @State private var llmResult: String?
    @State private var llmAdvancedExpanded = false

    var body: some View {
        SettingsPane(title: "服務") {
            Text("Voicecribe 只會把錄音送到你在下面指定的語音轉文字伺服器，錄音不會存檔。開啟潤飾時，轉寫出來的文字會送到你指定的文字模型伺服器。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SettingsSection(title: "語音轉文字（Cohere Transcribe）") {
                SettingsRow(title: "使用 Mock 轉寫", detail: "伺服器還沒架好時，用範例文字測試整個流程。") {
                    Toggle("", isOn: $state.settings.sttUseMock)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Group {
                    SettingsRow(title: "伺服器位址", detail: "vLLM 的 OpenAI 相容 API") {
                        TextField("", text: $state.settings.sttEndpoint, prompt: Text(AppSettings.defaultSTTEndpoint))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: SettingsFont.controlWidth)
                    }
                    AdvancedDisclosureRow(
                        isExpanded: $advancedExpanded,
                        summary: state.settings.sttModel
                    )
                    if advancedExpanded {
                        VStack(spacing: 0) {
                            SettingsSubRow(title: "模型名稱", detail: "和 vllm serve 的 --served-model-name 相同。") {
                                TextField("", text: $state.settings.sttModel, prompt: Text(AppSettings.defaultSTTModel))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: SettingsFont.controlWidth)
                            }
                            SettingsSubRow(title: "API Key", detail: "選填。伺服器有設定 --api-key 時才需要。", isLast: true) {
                                SecureField("", text: $state.settings.sttAPIKey)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: SettingsFont.controlWidth)
                            }
                        }
                        .background(Color.primary.opacity(0.025))
                        .overlay(alignment: .bottom) { Divider() }
                        .transition(Motion.reveal)
                    }
                    SettingsRow(title: "送出字典詞彙", detail: "把字典詞彙當作 prompt 一起送出。") {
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
            .animation(Motion.standard, value: advancedExpanded)

            SettingsSection(title: "文字模型") {
                SettingsRow(title: "使用 Mock", detail: "伺服器還沒架好時，用範例結果測試整個流程。") {
                    Toggle("", isOn: $state.settings.llmUseMock)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Group {
                    SettingsRow(title: "伺服器位址", detail: "OpenAI 相容的 chat API") {
                        TextField("", text: $state.settings.llmEndpoint, prompt: Text(AppSettings.defaultLLMEndpoint))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: SettingsFont.controlWidth)
                    }
                    AdvancedDisclosureRow(
                        isExpanded: $llmAdvancedExpanded,
                        summary: state.settings.llmModel
                    )
                    if llmAdvancedExpanded {
                        VStack(spacing: 0) {
                            SettingsSubRow(title: "模型名稱", detail: "和 vllm serve 的 --served-model-name 相同。") {
                                TextField("", text: $state.settings.llmModel, prompt: Text(AppSettings.defaultLLMModel))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: SettingsFont.controlWidth)
                            }
                            SettingsSubRow(title: "API Key", detail: "選填。伺服器有設定 --api-key 時才需要。", isLast: true) {
                                SecureField("", text: $state.settings.llmAPIKey)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: SettingsFont.controlWidth)
                            }
                        }
                        .background(Color.primary.opacity(0.025))
                        .overlay(alignment: .bottom) { Divider() }
                        .transition(Motion.reveal)
                    }
                }
                .disabled(state.settings.llmUseMock)
                TestRow(
                    label: "測試連線",
                    detail: "送出一句話，確認伺服器有回應。",
                    testing: llmTesting,
                    result: llmResult,
                    action: testLLM
                )
            }
            .animation(Motion.standard, value: llmAdvancedExpanded)

            SettingsSection(title: "潤飾") {
                SettingsRow(title: "口述後潤飾", detail: "轉寫完先交給文字模型整理，再插入。失敗時插入原文。") {
                    Toggle("", isOn: $state.settings.polishEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                PromptEditorRow(
                    title: "System Prompt",
                    text: $state.settings.polishSystemPrompt,
                    defaultValue: AppSettings.defaultPolishSystemPrompt
                )
            }
        }
    }

    private func testLLM() {
        llmTesting = true
        llmResult = nil
        let settings = state.settings
        let provider = AppCoordinator.makeLLM(settings)
        let request = ChatRequest(
            systemPrompt: PolishPrompt.system(base: settings.effectivePolishSystemPrompt, dictionary: []),
            userMessage: PolishPrompt.userMessage("嗯那個測試一下")
        )
        Task {
            do {
                let text = try await provider.complete(request).trimmingCharacters(in: .whitespacesAndNewlines)
                let prefix = settings.llmUseMock ? "✅ Mock 模式正常" : "✅ 伺服器有回應"
                llmResult = text.isEmpty ? "\(prefix)（回應是空的）" : "\(prefix)：\(text)"
            } catch {
                llmResult = "❌ \(error.localizedDescription)"
            }
            llmTesting = false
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
}

/// 「進階設定」：按一下展開或收合模型名稱與 API Key。收合時右邊顯示目前的模型名稱。
private struct AdvancedDisclosureRow: View {
    @Binding var isExpanded: Bool
    let summary: String
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("進階設定")
                        Text("模型名稱、API Key")
                            .font(.system(size: SettingsFont.detail))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    if !isExpanded && !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: SettingsFont.detail))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 200, alignment: .trailing)
                            .transition(.opacity)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.primary.opacity(hovering ? 0.03 : 0))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .accessibilityLabel(isExpanded ? "收合進階設定" : "展開進階設定")
            if !isExpanded {
                Divider().padding(.leading, 16)
            }
        }
    }
}

/// 「進階設定」裡的子項目：往右縮排，左邊一條細線。
private struct SettingsSubRow<Control: View>: View {
    let title: String
    var detail: String?
    var isLast = false
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.system(size: SettingsFont.detail))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.15))
                    .frame(width: 2)
            }
            Spacer(minLength: 12)
            control
                .layoutPriority(1)
        }
        .padding(.leading, 30)
        .padding(.trailing, 16)
        .padding(.vertical, 12)
    }
}

/// 可編輯的多行 Prompt：標題列右邊「還原預設」，下方是可捲動的編輯框。
private struct PromptEditorRow: View {
    let title: String
    @Binding var text: String
    let defaultValue: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Spacer(minLength: 12)
                Button("還原預設") { text = defaultValue }
                    .buttonStyle(.link)
                    .disabled(text == defaultValue)
            }
            TextEditor(text: $text)
                .font(.system(size: SettingsFont.detail + 1))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
                .frame(height: 190)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.15))
                )
                .accessibilityLabel(title)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

private struct TestRow: View {
    let label: String
    let detail: String
    let testing: Bool
    let result: String?
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(label)
                    Text(detail)
                        .font(.system(size: SettingsFont.detail))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if testing {
                    ProgressView()
                        .controlSize(.small)
                        .transition(.opacity)
                }
                Button(testing ? "測試中…" : label, action: action)
                    .disabled(testing)
                    .layoutPriority(1)
            }
            if let result {
                Text(result)
                    .font(.system(size: SettingsFont.detail))
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(Motion.reveal)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .animation(Motion.standard, value: testing)
        .animation(Motion.standard, value: result)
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
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Voicecribe")
                        .font(.system(size: 22, weight: .semibold))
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
                .font(.system(size: SettingsFont.detail))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
