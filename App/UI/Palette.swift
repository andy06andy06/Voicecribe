import SwiftUI

/// 主視窗用的顏色：深色與淺色各一組。用 colorScheme 決定，不用 NSColor 的動態顏色，
/// 這樣產生分享圖片（ImageRenderer）時，指定的 colorScheme 也會套用。
struct Palette {
    let scheme: ColorScheme

    private var dark: Bool { scheme == .dark }

    /// 聚焦式背景：中間最深，往四周稍微變淺（淺色外觀則是中間最亮，四周稍暗）。
    var backgroundCenter: Color { dark ? Color(hex: 0x18181A) : Color(hex: 0xFBFBFC) }
    var backgroundMiddle: Color { dark ? Color(hex: 0x1B1B1D) : Color(hex: 0xF6F6F8) }
    var backgroundEdge: Color { dark ? Color(hex: 0x252528) : Color(hex: 0xEBEBEE) }

    /// 側欄的圓角面板。
    var sidebar: Color { dark ? Color(hex: 0x202022) : Color(hex: 0xEEEEF1) }
    var sidebarBorder: Color { dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06) }

    /// 首頁主視覺大卡：左半邊與右半邊。
    var hero: Color { dark ? Color(hex: 0x24262C) : Color.white }
    var heroAside: Color { dark ? Color(hex: 0x2B2F39) : Color(hex: 0xEEF2FB) }
    var heroBorder: Color { dark ? Color.white.opacity(0.07) : Color.black.opacity(0.07) }

    /// 品牌主色（音波、熱力圖、長條）。
    var accent: Color { dark ? Color(hex: 0x4F8CFF) : Color(hex: 0x2F6FE8) }
    /// 「省下 X 分鐘」標籤。
    var badgeFill: Color { accent.opacity(dark ? 0.16 : 0.12) }
    var badgeText: Color { dark ? Color(hex: 0xA9C6FF) : Color(hex: 0x1F56C4) }

    /// 按鍵膠囊（主視覺大卡裡的大顆 Fn）。
    var keyFill: Color { dark ? Color(hex: 0x3A3F4B) : Color.white }
    var keyBorder: Color { dark ? Color.white.opacity(0.14) : Color.black.opacity(0.14) }
    var keyShadow: Color { dark ? Color(hex: 0x1D2027) : Color.black.opacity(0.12) }

    /// 沒有資料的格子、比較用的灰色長條。
    var empty: Color { dark ? Color(hex: 0x303034) : Color(hex: 0xE4E4E8) }
    var muted: Color { dark ? Color(hex: 0x5A5A60) : Color(hex: 0xB4B4BA) }

    /// 聚焦式背景。center 是焦點的位置（主視窗偏右，對準內容區；分享圖片在正中央）。
    func focusBackground(center: UnitPoint = .center) -> some View {
        GeometryReader { proxy in
            RadialGradient(
                stops: [
                    .init(color: backgroundCenter, location: 0),
                    .init(color: backgroundMiddle, location: 0.55),
                    .init(color: backgroundEdge, location: 1),
                ],
                center: center,
                startRadius: 0,
                endRadius: max(proxy.size.width, proxy.size.height) * 0.75
            )
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// App 圖示的主體（藍色音波＋三條灰線），不含深色底。用向量畫，任何大小都清楚。
/// 寬高比約 292:210。
/// 淺色外觀時三條線改成深灰，才看得到。
struct AppGlyph: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let lines: [Color] = scheme == .dark
            ? [Color(hex: 0xF2F2F2), Color(hex: 0xC8C8C8), Color(hex: 0x9A9A9A)]
            : [Color(hex: 0x3A3A3C), Color(hex: 0x6E6E73), Color(hex: 0xA1A1A6)]
        Canvas { context, size in
            // 圖示原始座標（512 × 512 的圖示中，主體所在的 292 × 210 範圍）
            let origin = CGPoint(x: 110, y: 150)
            let scale = min(size.width / 292, size.height / 210)
            let offset = CGPoint(
                x: (size.width - 292 * scale) / 2,
                y: (size.height - 210 * scale) / 2
            )
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                let r = CGRect(
                    x: offset.x + (x - origin.x) * scale,
                    y: offset.y + (y - origin.y) * scale,
                    width: w * scale,
                    height: h * scale
                )
                return Path(roundedRect: r, cornerRadius: 10.5 * scale)
            }
            let barTop = offset.y
            let barBottom = offset.y + 210 * scale
            let gradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(hex: 0x8F9DFF), Color(hex: 0x4C5CF5)]),
                startPoint: CGPoint(x: 0, y: barTop),
                endPoint: CGPoint(x: 0, y: barBottom)
            )
            for bar in [(117.0, 226.0, 60.0), (153, 185, 141), (190, 155, 200), (227, 201, 110)] {
                context.fill(rect(bar.0, bar.1, 21, bar.2), with: gradient)
            }
            context.fill(rect(280, 196, 116, 21), with: .color(lines[0]))
            context.fill(rect(280, 245, 96, 21), with: .color(lines[1]))
            context.fill(rect(280, 294, 65, 21), with: .color(lines[2]))
        }
        .accessibilityHidden(true)
    }
}
