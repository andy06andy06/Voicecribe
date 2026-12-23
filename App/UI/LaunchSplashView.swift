import Combine
import SwiftUI

/// 觸發開場動畫：play() 讓主視窗蓋上一層新的動畫，播完後 finish 收起來。
@MainActor
final class LaunchSplashTrigger: ObservableObject {
    @Published private(set) var playID: Int?
    private var counter = 0

    func play() {
        counter += 1
        playID = counter
    }

    func finish(_ id: Int) {
        if playID == id { playID = nil }
    }
}

/// 要求主視窗打開設定（選單的「設定…」、⌘,）。主視窗剛打開時，等開場動畫播完才打開。
@MainActor
final class SettingsRequest: ObservableObject {
    @Published var pending = false
}

/// 開啟主視窗時蓋在上面的開場動畫（不到 1 秒）：App 圖示的主體（音波＋文字線，不含深色底）淡入，
/// 左邊四條音波從左到右依序伸縮一輪，接著整層淡出露出首頁。
struct LaunchSplashView: View {
    var onFinished: () -> Void

    @State private var start = Date()
    /// 聖誕期間（12/20–12/26）：音波換成紅、金、綠，最高那條戴一頂小聖誕帽。
    @State private var festive = Festive.christmas
    @Environment(\.colorScheme) private var colorScheme

    static let duration: TimeInterval = 0.95
    /// 主體的寬度；高度依 LaunchIcon 的比例。
    private static let iconWidth: CGFloat = 150

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(start)
            ZStack {
                // 和主視窗相同的聚焦式背景，淡出時不會看到色差
                Palette(scheme: colorScheme)
                    .focusBackground(center: UnitPoint(x: 0.58, y: 0.45))
                LaunchIcon(barScales: (0..<4).map { Self.barScale(index: $0, at: t) }, festive: festive)
                    .frame(width: Self.iconWidth, height: Self.iconWidth * LaunchIcon.height / LaunchIcon.width)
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

/// App 圖示的主體（藍色音波＋三條文字線），不含深色底；barScales 是四條音波以各自中心的垂直縮放。
/// 座標和 AppGlyph 相同（512 × 512 的圖示中，主體在 (110, 150) 起、292 × 210 的範圍），
/// 上下各多留 85 的空間給拉長的音波和聖誕帽。淺色外觀時三條線是深灰。
/// festive 時音波是紅、金、綠的純色，第三條（最高的）戴聖誕帽，帽子跟著那條音波的上緣移動。
private struct LaunchIcon: View {
    var barScales: [CGFloat]
    var festive = false
    @Environment(\.colorScheme) private var scheme

    static let width: CGFloat = 292
    static let height: CGFloat = 380
    private static let hatBar = 2
    private static let padding: CGFloat = (height - 210) / 2
    private static let bars: [(CGFloat, CGFloat, CGFloat)] = [(117, 226, 60), (153, 185, 141), (190, 155, 200), (227, 201, 110)]
    private static let lines: [(CGFloat, CGFloat)] = [(196, 116), (245, 96), (294, 65)]

    var body: some View {
        let lineColors: [Color] = scheme == .dark
            ? [Color(hex: 0xF2F2F2), Color(hex: 0xC8C8C8), Color(hex: 0x9A9A9A)]
            : [Color(hex: 0x3A3A3C), Color(hex: 0x6E6E73), Color(hex: 0xA1A1A6)]
        Canvas { context, size in
            let s = min(size.width / Self.width, size.height / Self.height)
            let offset = CGPoint(x: (size.width - Self.width * s) / 2, y: (size.height - Self.height * s) / 2)
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: offset.x + (x - 110) * s, y: offset.y + (y - 150 + Self.padding) * s, width: w * s, height: h * s)
            }
            // 漸層對齊整個主體的高度，和 AppGlyph 一樣
            let gradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(hex: 0x8F9DFF), Color(hex: 0x4C5CF5)]),
                startPoint: CGPoint(x: 0, y: offset.y + Self.padding * s),
                endPoint: CGPoint(x: 0, y: offset.y + (Self.padding + 210) * s))
            let festiveColors = festive ? Festive.splashBars(scheme) : []
            for (i, bar) in Self.bars.enumerated() {
                let scale = i < barScales.count ? barScales[i] : 1
                let height = bar.2 * scale
                let r = rect(bar.0, bar.1 + (bar.2 - height) / 2, 21, height)
                let shape = Path(roundedRect: r, cornerRadius: min(10.5 * s, r.width / 2, r.height / 2))
                if i < festiveColors.count {
                    context.fill(shape, with: .color(festiveColors[i]))
                } else {
                    context.fill(shape, with: gradient)
                }
            }
            if festive {
                // 音波以中心縮放，上緣移動 -(高度 / 2) × (縮放 - 1)
                let bar = Self.bars[Self.hatBar]
                let scale = Self.hatBar < barScales.count ? barScales[Self.hatBar] : 1
                let shift = -bar.2 / 2 * (scale - 1)
                var hat = context
                hat.translateBy(x: offset.x - 110 * s, y: offset.y + (Self.padding - 150 + shift) * s)
                hat.scaleBy(x: s, y: s)
                Self.drawHat(in: &hat, red: Festive.hatRed(scheme))
            }
            for (i, line) in Self.lines.enumerated() {
                context.fill(Path(roundedRect: rect(280, line.0, line.1, 21), cornerRadius: 10.5 * s), with: .color(lineColors[i]))
            }
        }
        .accessibilityHidden(true)
    }

    /// 聖誕帽（圖示座標）：紅色帽身、白色帽緣和毛球。
    private static func drawHat(in context: inout GraphicsContext, red: Color) {
        var body = Path()
        body.move(to: CGPoint(x: 188, y: 152))
        body.addCurve(to: CGPoint(x: 222, y: 126), control1: CGPoint(x: 192, y: 134), control2: CGPoint(x: 204, y: 124))
        body.addCurve(to: CGPoint(x: 213, y: 152), control1: CGPoint(x: 214, y: 132), control2: CGPoint(x: 212, y: 142))
        body.closeSubpath()
        context.fill(body, with: .color(red))
        let edge = Color(hex: 0xE4E4E8)
        for trim in [Path(roundedRect: CGRect(x: 185, y: 147, width: 31, height: 9), cornerRadius: 4.5),
                     Path(ellipseIn: CGRect(x: 217.5, y: 120.5, width: 11, height: 11))] {
            context.fill(trim, with: .color(.white))
            context.stroke(trim, with: .color(edge), lineWidth: 1.5)
        }
    }
}
