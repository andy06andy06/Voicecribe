import SwiftUI

/// 底部浮動元件：聆聽中的膠囊、Thinking 膠囊，以及各種提示卡片。
/// 外觀依照 Typeless 的錄影：黑色膠囊、細邊框、左 ✕ 右 ✓、中間 13 條白色波形。
///
/// 動畫：
/// - 出現：從略小、略低的位置淡入並放大到原尺寸；消失時反過來。
/// - 狀態切換：三種外框共用同一個 matchedGeometryEffect，外框會從舊的大小變形成新的大小，裡面的內容交叉淡入淡出。
struct OverlayView: View {
    @EnvironmentObject var model: OverlayModel
    @Namespace private var chrome

    var body: some View {
        let collapsed = model.state == .hidden && !Motion.reduceMotion
        OverlayContent(state: model.state, chrome: chrome)
            .fixedSize()
            .scaleEffect(collapsed ? 0.94 : 1, anchor: .bottom)
            .offset(y: collapsed ? 4 : 0)
            .padding(Metrics.overlayInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

/// OverlayController 用來量大小的版本：和 OverlayView 的排版相同，但不填滿 panel。
struct OverlayMeasureView: View {
    let state: OverlayState
    @Namespace private var chrome

    var body: some View {
        OverlayContent(state: state, chrome: chrome)
            .fixedSize()
            .padding(Metrics.overlayInset)
            .fixedSize()
    }
}

private struct OverlayContent: View {
    @EnvironmentObject var model: OverlayModel
    let state: OverlayState
    let chrome: Namespace.ID

    var body: some View {
        ZStack(alignment: .bottom) {
            switch state {
            case .hidden:
                EmptyView()
            case .listening:
                ListeningPill(chrome: chrome)
                    .transition(.opacity)
            case .asking:
                AskingPill(chrome: chrome)
                    .transition(.opacity)
            case .thinking:
                ThinkingPill(chrome: chrome)
                    .transition(.opacity)
            case .answer:
                AnswerCard(chrome: chrome)
                    .transition(.opacity)
            case .toast(let toast):
                ToastCard(toast: toast, chrome: chrome)
                    .id(model.toastToken)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - 共用外觀

private enum OverlayStyle {
    static let chromeID = "overlay-chrome"
    static let border = Color.white.opacity(0.16)
    static let shadow = Color.black.opacity(0.3)
    static let shadowRadius: CGFloat = 6
    static let shadowY: CGFloat = 2
    static let cardRadius: CGFloat = 14
}

private struct PillBackground: View {
    var body: some View {
        Capsule()
            .fill(Color.black)
            .overlay(Capsule().strokeBorder(OverlayStyle.border, lineWidth: 1))
            .shadow(color: OverlayStyle.shadow, radius: OverlayStyle.shadowRadius, y: OverlayStyle.shadowY)
    }
}

/// 提示卡片的外框：深色半透明材質，邊框與陰影和膠囊相同。
private struct ToastBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OverlayStyle.cardRadius, style: .continuous)
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(Color(white: 0.08).opacity(0.78))
        }
        .environment(\.colorScheme, .dark)
        .overlay(shape.strokeBorder(OverlayStyle.border, lineWidth: 1))
        .shadow(color: OverlayStyle.shadow, radius: OverlayStyle.shadowRadius, y: OverlayStyle.shadowY)
    }
}

/// 膠囊上的圓形按鈕：滑鼠移上去時微亮，按下時以 spring 縮小。
private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        PillButtonBody(configuration: configuration)
    }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .brightness(hovering ? 0.1 : 0)
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

private struct PillCircleIcon: View {
    let symbol: String
    let size: CGFloat
    let foreground: Color
    let fill: Color

    var body: some View {
        ZStack {
            Circle().fill(fill)
            Image(systemName: symbol)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(foreground)
        }
        .frame(width: 24, height: 24)
    }
}

// MARK: - 聆聽中

private struct ListeningPill: View {
    @EnvironmentObject var model: OverlayModel
    let chrome: Namespace.ID
    /// 直接問時，波形左邊多一個「問答」標示。
    var asking = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: model.onCancel) {
                PillCircleIcon(symbol: "xmark", size: 10, foreground: .white, fill: Color.white.opacity(0.2))
            }
            .buttonStyle(PillButtonStyle())
            .help("取消（Esc）")

            if asking {
                Text("問答")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(red: 0.55, green: 0.8, blue: 1.0)))
            }

            WaveformView(levels: model.levels)
                .frame(width: 52, height: 18)

            Button(action: model.onConfirm) {
                PillCircleIcon(symbol: "checkmark", size: 11, foreground: .black, fill: .white)
            }
            .buttonStyle(PillButtonStyle())
            .help("完成")
        }
        .padding(5)
        .background {
            PillBackground()
                .matchedGeometryEffect(id: OverlayStyle.chromeID, in: chrome)
        }
    }
}

/// 13 條白色波形；沒有聲音時是一排點。中間的條比較高，左右對稱遞減。
struct WaveformView: View {
    var levels: [CGFloat]

    private static func envelope(_ index: Int, count: Int) -> CGFloat {
        guard count > 1 else { return 1 }
        let x = CGFloat(index) / CGFloat(count - 1) // 0...1
        return 0.35 + 0.65 * sin(x * .pi)
    }

    /// 音量變化用反應快、幾乎不回彈的 spring，比線性的 easeOut 平順。
    private var levelAnimation: Animation {
        Motion.reduceMotion
            ? .easeOut(duration: 0.08)
            : .interactiveSpring(response: 0.18, dampingFraction: 0.86)
    }

    var body: some View {
        GeometryReader { geo in
            let count = max(levels.count, 1)
            let spacing: CGFloat = 2
            let barWidth = max(1.5, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<levels.count, id: \.self) { i in
                    let level = levels[i] * Self.envelope(i, count: count)
                    let silent = levels[i] < 0.06
                    Capsule()
                        .fill(Color.white.opacity(silent ? 0.55 : 1))
                        .frame(width: silent ? 2 : barWidth,
                               height: silent ? 2 : max(4, geo.size.height * min(1, level * 1.3)))
                        .frame(width: barWidth)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(levelAnimation, value: levels)
        }
    }
}

// MARK: - 直接問：錄音中

/// 直接問的錄音膠囊。有選取內容時，上方顯示「已附上選取內容」，可以按 ✕ 拿掉這次的選取內容。
private struct AskingPill: View {
    @EnvironmentObject var model: OverlayModel
    let chrome: Namespace.ID

    var body: some View {
        VStack(spacing: 6) {
            if let selection = model.askSelection {
                HStack(spacing: 6) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 11, weight: .semibold))
                    Text("已附上選取內容")
                        .font(.system(size: 12, weight: .medium))
                    Button(action: model.onDetachSelection) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(CloseButtonStyle())
                    .help("這次不附上選取內容")
                }
                .foregroundStyle(Color.white)
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .padding(.vertical, 4)
                .background(ToastBackground())
                .help(AnswerText.previewLines(selection, count: 3))
            }
            ListeningPill(chrome: chrome, asking: true)
        }
    }
}

// MARK: - 直接問：回答卡片

enum AnswerStyle {
    static let minWidth: CGFloat = 520
    static let maxWidth: CGFloat = 900
    static let screenRatio: CGFloat = 0.45
    static let padding: CGFloat = 14

    /// 卡片寬度：螢幕可用寬度的 45%，介於 520 與 900 之間。
    static func width(forScreenWidth screenWidth: CGFloat) -> CGFloat {
        min(maxWidth, max(minWidth, (screenWidth * screenRatio).rounded()))
    }

    static func textWidth(for width: CGFloat) -> CGFloat { width - padding * 2 }
}

/// 回答文字：Markdown 只處理行內格式並保留換行，條列與段落照原樣顯示。串流中末端加一個游標。
/// 回答可以用滑鼠選取，再用 ⌘C 或右鍵「拷貝」複製。
struct AnswerText: View {
    let text: String
    let streaming: Bool
    let width: CGFloat

    var body: some View {
        Text(Self.render(text + (streaming ? " ▍" : "")))
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.92))
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(width: AnswerStyle.textWidth(for: width), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func render(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    static func previewLines(_ text: String, count: Int) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).prefix(count).joined(separator: "\n")
    }
}

/// OverlayController 用來量「回答全文需要多高」的版本。
struct AnswerMeasureView: View {
    @EnvironmentObject var model: OverlayModel

    var body: some View {
        AnswerText(text: model.askAnswer.isEmpty ? " " : model.askAnswer, streaming: model.askStreaming,
                   width: model.answerWidth)
            .fixedSize()
    }
}

private struct AnswerCard: View {
    @EnvironmentObject var model: OverlayModel
    let chrome: Namespace.ID
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .padding(.top, 2)
                Text(model.askQuestion)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: model.onCloseAnswer) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CloseButtonStyle())
                .help("關閉（Esc）")
            }

            if let selection = model.askSelection {
                SelectionRow(selection: selection)
            }

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 1)

            if let error = model.askError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.yellow)
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .lineLimit(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if model.askAnswer.isEmpty {
                Text("思考中…")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.55))
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            AnswerText(text: model.askAnswer, streaming: model.askStreaming, width: model.answerWidth)
                            Color.clear.frame(height: 1).id("answer-end")
                        }
                    }
                    .frame(width: AnswerStyle.textWidth(for: model.answerWidth), height: model.answerRegionHeight)
                    .onChange(of: model.askAnswer) { _, _ in
                        // 串流中自動捲到最後；使用者看完後往上捲不會被拉回來（串流結束後不再捲）。
                        if model.askStreaming { proxy.scrollTo("answer-end", anchor: .bottom) }
                    }
                }
            }

            HStack(spacing: 8) {
                Spacer()
                Button(copyLabel) {
                    model.onCopyAnswer()
                    copied = true
                }
                .buttonStyle(ToastButtonStyle())
                .disabled(model.askError == nil && (model.askAnswer.isEmpty || model.askStreaming))
                Button("關閉", action: model.onCloseAnswer)
                    .buttonStyle(ToastButtonStyle())
            }
        }
        .padding(AnswerStyle.padding)
        .frame(width: model.answerWidth)
        .background {
            ToastBackground()
                .matchedGeometryEffect(id: OverlayStyle.chromeID, in: chrome)
        }
        .onChange(of: model.askAnswer) { _, _ in copied = false }
    }

    private var copyLabel: String {
        if copied { return "已複製" }
        return model.askError == nil ? "複製" : "複製問題"
    }
}

/// 回答卡片上的選取內容：預設只顯示第一行，點 ▸ 展開前 6 行。
private struct SelectionRow: View {
    @EnvironmentObject var model: OverlayModel
    let selection: String

    var body: some View {
        Button {
            model.askSelectionExpanded.toggle()
            model.onLayoutChange()
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "paperclip")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.top, 2)
                Text(model.askSelectionExpanded
                     ? AnswerText.previewLines(selection, count: 6)
                     : "選取內容：" + (selection.split(separator: "\n").first.map(String.init) ?? ""))
                    .font(.system(size: 12, design: model.askSelectionExpanded ? .monospaced : .default))
                    .lineLimit(model.askSelectionExpanded ? 6 : 1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(model.askSelectionExpanded ? 90 : 0))
                    .padding(.top, 3)
            }
            .foregroundStyle(Color.white.opacity(0.6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.askSelectionExpanded ? "收合" : "展開選取內容")
    }
}

// MARK: - 處理中

private struct ThinkingPill: View {
    let chrome: Namespace.ID

    var body: some View {
        Text("Thinking")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.75))
            .padding(.horizontal, 18)
            .frame(height: 34)
            .background {
                ShimmerBackground()
                    .matchedGeometryEffect(id: OverlayStyle.chromeID, in: chrome)
            }
    }
}

/// 深色膠囊上有一道亮帶由左往右掃過。開啟「減少動態效果」時改成緩慢的明暗呼吸。
private struct ShimmerBackground: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.4) / 1.4) // 0...1
            GeometryReader { geo in
                let bandWidth = geo.size.width * 0.6
                ZStack(alignment: .leading) {
                    Color.black
                    if Motion.reduceMotion {
                        Color.white.opacity(0.06 + 0.06 * sin(Double(phase) * 2 * .pi))
                    } else {
                        LinearGradient(
                            colors: [Color.white.opacity(0), Color.white.opacity(0.2), Color.white.opacity(0)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: bandWidth)
                        .offset(x: -bandWidth + (geo.size.width + bandWidth) * phase)
                    }
                }
            }
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(OverlayStyle.border, lineWidth: 1))
        .shadow(color: OverlayStyle.shadow, radius: OverlayStyle.shadowRadius, y: OverlayStyle.shadowY)
    }
}

// MARK: - 提示卡片

private struct ToastCard: View {
    @EnvironmentObject var model: OverlayModel
    let toast: OverlayToast
    let chrome: Namespace.ID

    var body: some View {
        Group {
            switch toast {
            case .cancelled:
                HStack(spacing: 10) {
                    InfoIcon()
                    Text("轉錄已取消")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Button("撤銷", action: model.onUndo)
                        .buttonStyle(ToastButtonStyle())
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) {
                    // 撤銷還能按多久
                    CountdownBar(duration: model.toastDuration)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 3)
                }

            case .copyFallback(let text):
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        InfoIcon()
                        Text("複製最後的轉錄")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                    Text("\"\(text)\"")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .truncationMode(.tail)
                        .frame(maxWidth: 300)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("複製") { model.onCopy(text) }
                        .buttonStyle(ToastButtonStyle())
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 14)
                .frame(minWidth: 280)
                .overlay(alignment: .topTrailing) {
                    Button(action: model.onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(CloseButtonStyle())
                    .help("關閉")
                    .padding(8)
                }

            case .info(let message), .error(let message):
                HStack(spacing: 10) {
                    if case .error = toast {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.yellow)
                    } else {
                        InfoIcon()
                    }
                    Text(message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        // 錯誤訊息常常超過一行：放寬寬度並允許三行，避免重要的提示被截掉
                        .lineLimit(3)
                        .frame(maxWidth: 380, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .background {
            ToastBackground()
                .matchedGeometryEffect(id: OverlayStyle.chromeID, in: chrome)
        }
    }
}

/// 卡片底部的細線，從滿格線性縮到 0，表示卡片還會停留多久。
private struct CountdownBar: View {
    let duration: TimeInterval
    @State private var remaining: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Color.white.opacity(0.3))
                .frame(width: max(0, geo.size.width * remaining), height: 2)
        }
        .frame(height: 2)
        .onAppear {
            guard duration > 0 else { return }
            withAnimation(.linear(duration: duration)) {
                remaining = 0
            }
        }
    }
}

private struct InfoIcon: View {
    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color(red: 0.38, green: 0.5, blue: 1.0))
    }
}

private struct ToastButtonStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        ToastButtonBody(configuration: configuration)
    }
}

private struct ToastButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    private var fillOpacity: Double {
        if configuration.isPressed { return 0.26 }
        return hovering ? 0.2 : 0.14
    }

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
                    .fill(Color.white.opacity(fillOpacity))
            )
            .contentShape(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .animation(Motion.hover, value: configuration.isPressed)
    }
}

/// 卡片右上角的 ✕：平常淡，滑鼠移上去變亮。
private struct CloseButtonStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        CloseButtonBody(configuration: configuration)
    }
}

private struct CloseButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(Color.white.opacity(configuration.isPressed ? 1 : (hovering ? 0.9 : 0.55)))
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
    }
}
