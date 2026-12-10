import SwiftUI

/// 錄音膠囊：聆聽中顯示波形與秒數，處理中顯示跳動的點，結束時顯示訊息。
struct OverlayView: View {
    @EnvironmentObject var model: OverlayModel

    var body: some View {
        ZStack {
            if model.state != .hidden {
                capsule
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: model.state)
    }

    private var capsule: some View {
        HStack(spacing: 10) {
            content
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.86))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .hidden:
            EmptyView()

        case .listening:
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
            WaveformView(levels: model.levels)
                .frame(width: 150, height: 24)
            if let start = model.recordingStart {
                ElapsedText(start: start)
            }
            Text("Esc")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.3)))

        case .processing:
            ProcessingDots()
            Text("轉寫中…")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))

        case .message(let text, let isError):
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Color.yellow : Color.green)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 240)
        }
    }
}

struct WaveformView: View {
    var levels: [CGFloat]

    var body: some View {
        GeometryReader { geo in
            let count = max(levels.count, 1)
            let spacing: CGFloat = 3
            let barWidth = max(1, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(Color.white)
                        .frame(width: barWidth, height: max(3, geo.size.height * min(1, level)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.linear(duration: 0.08), value: levels)
        }
    }
}

struct ElapsedText: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(start)))
            Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}

struct ProcessingDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3) { i in
                    let phase = sin(t * 6 - Double(i) * 0.7)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 6, height: 6)
                        .opacity(0.4 + 0.6 * (phase + 1) / 2)
                        .offset(y: -3 * CGFloat(max(0, phase)))
                }
            }
        }
    }
}
