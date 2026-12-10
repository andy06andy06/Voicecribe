import SwiftUI

/// 底部浮動元件：聆聽中的膠囊、Thinking 膠囊，以及各種提示卡片。
/// 外觀依照 Typeless 的錄影：黑色膠囊、細邊框、左 ✕ 右 ✓、中間 13 條白色波形。
struct OverlayView: View {
    @EnvironmentObject var model: OverlayModel

    var body: some View {
        content
            .scaleEffect(model.isDismissing ? 0.75 : 1)
            .opacity(model.isDismissing ? 0 : 1)
            .animation(.easeIn(duration: 0.2), value: model.isDismissing)
            .padding(6) // 留給陰影
            .fixedSize()
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .hidden:
            Color.clear.frame(width: 1, height: 1)
        case .listening:
            ListeningPill()
        case .thinking:
            ThinkingPill()
        case .toast(let toast):
            ToastCard(toast: toast)
        }
    }
}

// MARK: - 聆聽中

private struct ListeningPill: View {
    @EnvironmentObject var model: OverlayModel

    var body: some View {
        HStack(spacing: 8) {
            Button(action: model.onCancel) {
                ZStack {
                    Circle().fill(Color.white.opacity(0.2))
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(PillButtonStyle())
            .help("取消（Esc）")

            WaveformView(levels: model.levels)
                .frame(width: 52, height: 18)

            Button(action: model.onConfirm) {
                ZStack {
                    Circle().fill(Color.white)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.black)
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(PillButtonStyle())
            .help("完成")
        }
        .padding(5)
        .background(PillBackground())
    }
}

private struct PillBackground: View {
    var body: some View {
        Capsule()
            .fill(Color.black)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
    }
}

private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Circle())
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
            .animation(.easeOut(duration: 0.08), value: levels)
        }
    }
}

// MARK: - 處理中

private struct ThinkingPill: View {
    var body: some View {
        Text("Thinking")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.75))
            .padding(.horizontal, 18)
            .frame(height: 30)
            .background(
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.4) / 1.4) // 0...1
                    GeometryReader { geo in
                        let bandWidth = geo.size.width * 0.6
                        ZStack(alignment: .leading) {
                            Color(white: 0.08)
                            LinearGradient(
                                colors: [Color.white.opacity(0), Color.white.opacity(0.22), Color.white.opacity(0)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: bandWidth)
                            .offset(x: -bandWidth + (geo.size.width + bandWidth) * phase)
                        }
                    }
                }
                .clipShape(Capsule())
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
    }
}

// MARK: - 提示卡片

private struct ToastCard: View {
    @EnvironmentObject var model: OverlayModel
    let toast: OverlayToast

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
                .padding(.vertical, 8)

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
                            .foregroundStyle(Color.white.opacity(0.6))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                }

            case .info(let message), .error(let message):
                HStack(spacing: 10) {
                    if case .error = toast {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.yellow)
                    } else {
                        InfoIcon()
                    }
                    Text(message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .frame(maxWidth: 320, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(white: 0.11))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
        )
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
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.25 : 0.14))
            )
    }
}
