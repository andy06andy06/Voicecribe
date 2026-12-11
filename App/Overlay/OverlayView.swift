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
            case .thinking:
                ThinkingPill(chrome: chrome)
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

    var body: some View {
        HStack(spacing: 8) {
            Button(action: model.onCancel) {
                PillCircleIcon(symbol: "xmark", size: 10, foreground: .white, fill: Color.white.opacity(0.2))
            }
            .buttonStyle(PillButtonStyle())
            .help("取消（Esc）")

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
