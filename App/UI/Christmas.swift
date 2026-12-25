import SwiftUI
import VoicecribeCore

/// 聖誕期間（12/20–12/26）的小裝飾：首頁標題旁的「聖誕快樂」標籤、主視覺大卡上的小雪（淺色外觀）或
/// 小燈串（深色外觀）、開場動畫的節日配色。自動出現，沒有開關；分享圖片和口述膠囊不加。
enum Festive {
    /// 今天是不是聖誕期間（使用者電腦的當地日期）。
    static var christmas: Bool { Holidays.isChristmasSeason() }

    /// 開場動畫四條音波（由左到右）的顏色：紅、金、綠、紅。深色外觀用亮一點的同色系。
    static func splashBars(_ scheme: ColorScheme) -> [Color] {
        scheme == .dark
            ? [Color(hex: 0xD9695E), Color(hex: 0xE8B85A), Color(hex: 0x5DB487), Color(hex: 0xD9695E)]
            : [Color(hex: 0xC94A3F), Color(hex: 0xD4A24C), Color(hex: 0x2E7D5B), Color(hex: 0xC94A3F)]
    }

    /// 開場動畫聖誕帽的紅色。
    static func hatRed(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xD9695E) : Color(hex: 0xC94A3F)
    }
}

// MARK: - 首頁標題旁的標籤

/// 首頁標題旁的「聖誕快樂」小標籤。
struct HolidayTag: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 6) {
            ChristmasTree(dark: dark)
                .frame(width: 14, height: 16)
            Text("聖誕快樂")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(dark ? Color(hex: 0xF4AAA1) : Color(hex: 0xA8342A))
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(dark ? Color(hex: 0xD9695E).opacity(0.16) : Color(hex: 0xFCEDEB)))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("聖誕快樂")
    }
}

/// 小聖誕樹（14 × 16 的座標）：三層樹葉、樹幹和頂端的星星。
private struct ChristmasTree: View {
    let dark: Bool

    private static let outline: [CGPoint] = [
        CGPoint(x: 7, y: 2), CGPoint(x: 10.5, y: 6), CGPoint(x: 8.8, y: 6), CGPoint(x: 12, y: 10),
        CGPoint(x: 9.8, y: 10), CGPoint(x: 12.8, y: 14), CGPoint(x: 1.2, y: 14), CGPoint(x: 4.2, y: 10),
        CGPoint(x: 2, y: 10), CGPoint(x: 5.2, y: 6), CGPoint(x: 3.5, y: 6),
    ]

    var body: some View {
        Canvas { context, size in
            let s = min(size.width / 14, size.height / 16)
            var tree = Path()
            tree.addLines(Self.outline.map { CGPoint(x: $0.x * s, y: $0.y * s) })
            tree.closeSubpath()
            context.fill(tree, with: .color(dark ? Color(hex: 0x5DB487) : Color(hex: 0x2E7D5B)))
            context.fill(Path(CGRect(x: 6.1 * s, y: 14 * s, width: 1.8 * s, height: 2 * s)),
                         with: .color(dark ? Color(hex: 0xA0765A) : Color(hex: 0x8B5E3C)))
            context.fill(Path(ellipseIn: CGRect(x: 5.5 * s, y: 0.3 * s, width: 3 * s, height: 3 * s)),
                         with: .color(dark ? Color(hex: 0xE8B85A) : Color(hex: 0xD4A24C)))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 主視覺大卡上的裝飾

/// 主視覺大卡上的聖誕裝飾：淺色外觀是慢慢飄下的小雪，深色外觀是上緣一排會輕輕明暗的小燈。
/// 蓋在卡片內容上面，不接收滑鼠；由 HeroCard 切到卡片的圓角裡面。
struct HeroHolidayDecoration: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if scheme == .dark {
                LightString()
            } else {
                SnowLayer()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 每秒約 24 格的小動畫；系統開著「減少動態效果」時畫成靜止的樣子（time 為 nil）。
/// 視窗不在前景（切到別的 App、最小化）時停在目前這一格，回到視窗再動。
private struct FestiveTimeline<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @ViewBuilder let content: (TimeInterval?) -> Content

    var body: some View {
        if reduceMotion {
            content(nil)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: activeState == .inactive)) { context in
                content(context.date.timeIntervalSinceReferenceDate)
            }
        }
    }
}

/// 淺色外觀的小雪：14 片雪花和小圓點散在卡片上，每片花 7～10 秒往右下飄一小段，頭尾淡入淡出。
private struct SnowLayer: View {
    /// 每片的位置（卡片寬高的比例）與大小；大小 0 是直徑 5 的小圓點。
    private static let spots: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
        (0.04, 0.18, 12), (0.12, 0.62, 0), (0.21, 0.30, 10), (0.30, 0.74, 0), (0.38, 0.12, 14), (0.44, 0.52, 0),
        (0.09, 0.40, 0), (0.26, 0.08, 0), (0.53, 0.22, 9), (0.60, 0.66, 0), (0.72, 0.14, 11), (0.83, 0.58, 0),
        (0.92, 0.26, 12), (0.66, 0.40, 0),
    ]
    private static let snow = Color(hex: 0xA6B9DC)

    /// 六角雪花（24 × 24 的座標，線寬 2）。
    private static let flake: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 12, y: 2))
        path.addLine(to: CGPoint(x: 12, y: 22))
        path.move(to: CGPoint(x: 3.3, y: 7))
        path.addLine(to: CGPoint(x: 20.7, y: 17))
        path.move(to: CGPoint(x: 3.3, y: 17))
        path.addLine(to: CGPoint(x: 20.7, y: 7))
        path.move(to: CGPoint(x: 9, y: 4))
        path.addLine(to: CGPoint(x: 12, y: 6))
        path.addLine(to: CGPoint(x: 15, y: 4))
        path.move(to: CGPoint(x: 9, y: 20))
        path.addLine(to: CGPoint(x: 12, y: 18))
        path.addLine(to: CGPoint(x: 15, y: 20))
        return path
    }()

    var body: some View {
        FestiveTimeline { time in
            Canvas { context, size in
                for (index, spot) in Self.spots.enumerated() {
                    let motion = Self.motion(index: index, time: time)
                    let x = spot.x * size.width + motion.dx
                    let y = spot.y * size.height + motion.dy
                    var layer = context
                    if spot.size > 0 {
                        layer.opacity = motion.alpha
                        layer.translateBy(x: x, y: y)
                        layer.scaleBy(x: spot.size / 24, y: spot.size / 24)
                        layer.stroke(Self.flake, with: .color(Self.snow),
                                     style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    } else {
                        layer.opacity = 0.8 * motion.alpha
                        layer.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 5, height: 5)), with: .color(Self.snow))
                    }
                }
            }
        }
    }

    /// 第 index 片在時間 time 的位移與不透明度：往右 10、往下 56，頭尾 15% 淡入淡出；每片的速度和起點錯開。
    private static func motion(index: Int, time: TimeInterval?) -> (dx: CGFloat, dy: CGFloat, alpha: Double) {
        guard let time else { return (0, 0, 1) }
        let duration = 7 + Double(index % 4)
        let start = (Double(index) * 1.3).truncatingRemainder(dividingBy: 8)
        let p = (time + start).truncatingRemainder(dividingBy: duration) / duration
        let fade = p < 0.15 ? p / 0.15 : (p > 0.85 ? (1 - p) / 0.15 : 1)
        return (CGFloat(10 * p), CGFloat(-28 + 56 * p), fade)
    }
}

/// 深色外觀的小燈串：卡片上緣一條彎彎的電線，掛著 11 顆金、紅、綠輪流的小燈，每顆約 3 秒輕輕暗下再亮回來。
private struct LightString: View {
    private static let count = 11
    /// 電線在設計稿裡是 880 寬、每 80 一個彎，燈掛在每個彎的最低點。
    private static let designWidth: CGFloat = 880
    private static let span: CGFloat = 80
    private static let bulbs: [(color: Color, glow: Double)] = [
        (Color(hex: 0xE8B85A), 0.55), (Color(hex: 0xD9695E), 0.5), (Color(hex: 0x5DB487), 0.5),
    ]

    var body: some View {
        FestiveTimeline { time in
            Canvas { context, size in
                let scale = size.width / Self.designWidth
                var wire = Path()
                wire.move(to: CGPoint(x: 0, y: 3))
                for i in 0..<Self.count {
                    wire.addQuadCurve(
                        to: CGPoint(x: CGFloat(i + 1) * Self.span * scale, y: 3),
                        control: CGPoint(x: (CGFloat(i) * Self.span + Self.span / 2) * scale, y: 17))
                }
                context.stroke(wire, with: .color(Color(hex: 0x4A4E57)), lineWidth: 1.5)

                for i in 0..<Self.count {
                    let x = (CGFloat(i) * Self.span + Self.span / 2) * scale
                    context.fill(Path(roundedRect: CGRect(x: x - 2, y: 8, width: 4, height: 3), cornerRadius: 1),
                                 with: .color(Color(hex: 0x5A5E68)))
                    let bulb = Self.bulbs[i % Self.bulbs.count]
                    let shape = Path(roundedRect: CGRect(x: x - 3.5, y: 11, width: 7, height: 10), cornerRadius: 3.5)
                    context.drawLayer { layer in
                        layer.opacity = Self.brightness(index: i, time: time)
                        layer.addFilter(.shadow(color: bulb.color.opacity(bulb.glow), radius: 4.5))
                        layer.fill(shape, with: .color(bulb.color))
                    }
                }
            }
        }
        .frame(height: 30)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// 1 → 0.45 → 1，每顆的起點錯開。
    private static func brightness(index: Int, time: TimeInterval?) -> Double {
        guard let time else { return 1 }
        let p = (time + Double(index) * 0.9).truncatingRemainder(dividingBy: 3.2) / 3.2
        return 0.45 + 0.55 * (1 + cos(2 * .pi * p)) / 2
    }
}
