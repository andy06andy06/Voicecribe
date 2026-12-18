import SwiftUI

/// 開啟主視窗時蓋在上面的開場動畫（不到 1 秒）：App 圖示淡入，左邊四條音波從左到右依序伸縮一輪，
/// 接著整層淡出露出首頁。圖示照 Design/AppIcon.svg 用向量畫（1024 × 1024 的座標）。
struct LaunchSplashView: View {
    var onFinished: () -> Void

    @State private var start = Date()
    @Environment(\.colorScheme) private var colorScheme

    static let duration: TimeInterval = 0.95
    private static let iconSize: CGFloat = 112

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(start)
            ZStack {
                // 和主視窗相同的聚焦式背景，淡出時不會看到色差
                Palette(scheme: colorScheme)
                    .focusBackground(center: UnitPoint(x: 0.58, y: 0.45))
                LaunchIcon(barScales: (0..<4).map { Self.barScale(index: $0, at: t) })
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .opacity(Self.value(at: t, [(0, 0), (0.12, 1)]))
                    .scaleEffect(Self.value(at: t, [(0, 0.9), (0.15, 1), (0.70, 1), (0.95, 1.06)]))
            }
            .opacity(Self.value(at: t, [(0, 1), (0.70, 1), (0.95, 0)]))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task {
            try? await Task.sleep(for: .seconds(Self.duration))
            onFinished()
        }
    }

    /// 第 index 條音波在時間 t 的垂直縮放：從左到右每條晚 0.07 秒，拉長、縮短、回原狀。
    static func barScale(index: Int, at t: TimeInterval) -> CGFloat {
        let local = t - (0.10 + Double(index) * 0.07)
        return value(at: local, [(0, 1), (0.10, 1.35), (0.21, 0.62), (0.32, 1)])
    }

    /// 關鍵影格之間用 sine ease-in-out 內插；第一格之前和最後一格之後保持端點的值。
    static func value(at t: TimeInterval, _ frames: [(TimeInterval, CGFloat)]) -> CGFloat {
        guard let first = frames.first, let last = frames.last else { return 1 }
        if t <= first.0 { return first.1 }
        if t >= last.0 { return last.1 }
        for (a, b) in zip(frames, frames.dropFirst()) where t <= b.0 {
            let x = (t - a.0) / max(b.0 - a.0, 0.0001)
            let eased = (1 - cos(.pi * x)) / 2
            return a.1 + (b.1 - a.1) * CGFloat(eased)
        }
        return last.1
    }
}

/// App 圖示；barScales 是四條音波的垂直縮放（以圖示中線為中心）。
private struct LaunchIcon: View {
    var barScales: [CGFloat]

    /// SVG 裡四條音波的 x、y、高度（寬 44、圓角 22，中心都在 y = 512）。
    private static let bars: [(CGFloat, CGFloat, CGFloat)] = [(232, 452, 120), (306, 372, 280), (380, 312, 400), (454, 402, 220)]
    private static let lines: [(CGFloat, CGFloat, Double)] = [(392, 232, 0.95), (490, 190, 0.75), (588, 130, 0.55)]

    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 1024
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
            }
            let plate = Path(roundedRect: rect(100, 100, 824, 824), cornerRadius: 185 * s, style: .continuous)

            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(0.35), radius: 14 * s, x: 0, y: 12 * s))
                layer.fill(plate, with: .linearGradient(
                    Gradient(colors: [Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x3E / 255),
                                      Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x18 / 255)]),
                    startPoint: CGPoint(x: 0, y: 100 * s), endPoint: CGPoint(x: 0, y: 924 * s)))
            }
            context.fill(plate, with: .linearGradient(
                Gradient(stops: [.init(color: .white.opacity(0.07), location: 0), .init(color: .white.opacity(0), location: 0.7)]),
                startPoint: CGPoint(x: 0, y: 100 * s), endPoint: CGPoint(x: 0, y: 924 * s)))
            context.stroke(
                Path(roundedRect: rect(101.5, 101.5, 821, 821), cornerRadius: 183.5 * s, style: .continuous),
                with: .color(.white.opacity(0.12)), lineWidth: 3 * s)

            for (i, bar) in Self.bars.enumerated() {
                let scale = i < barScales.count ? barScales[i] : 1
                let height = bar.2 * scale
                let r = rect(bar.0, 512 - height / 2, 44, height)
                context.fill(
                    Path(roundedRect: r, cornerRadius: min(22 * s, r.width / 2, r.height / 2)),
                    with: .linearGradient(
                        Gradient(colors: [Color(red: 0x8A / 255, green: 0x95 / 255, blue: 1),
                                          Color(red: 0x4A / 255, green: 0x5B / 255, blue: 0xF0 / 255)]),
                        startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
            }

            for line in Self.lines {
                context.fill(
                    Path(roundedRect: rect(560, line.0, line.1, 44), cornerRadius: 22 * s),
                    with: .color(.white.opacity(line.2)))
            }
        }
    }
}
