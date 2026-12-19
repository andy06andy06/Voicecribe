import Charts
import SwiftUI
import VoicecribeCore

/// 首頁：大標題＋分享按鈕、主視覺大卡（累計字數＋開始口述的提示）、三張統計卡、活躍度熱力圖與使用情境。
/// 主視窗的最小寬度（Metrics.windowMinSize）剛好放得下這個版面，所以不再切換成上下排列。
struct HomeView: View {
    @EnvironmentObject var state: AppState
    /// 內容區的寬度（MainView 從視窗大小算出來的），用來決定版面。
    @Environment(\.pageWidth) private var width

    /// 內容區（扣掉左右留白）的寬度。量到寬度之前先用最小寬度。
    private var contentWidth: CGFloat {
        guard width > 0 else { return Metrics.homeWideContentWidth }
        return max(0, min(width, Metrics.pageMaxWidth) - Metrics.pageHorizontalPadding * 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 16) {
                    Text("首頁")
                        .font(.pageTitle)
                    Spacer(minLength: 12)
                    ShareButton()
                }

                HomeDashboard(contentWidth: contentWidth, exporting: false)
            }
            // 內容寬度固定為算出來的可用寬度：裡面就算有東西太寬，也不會把整排卡片撐出視窗。
            .frame(width: width > 0 ? contentWidth : nil, alignment: .topLeading)
            .pageContent()
        }
    }
}

/// 首頁的儀表板內容。首頁與分享圖片共用；exporting 時不放按鈕、音波不動。
struct HomeDashboard: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var scheme
    let contentWidth: CGFloat
    let exporting: Bool

    static let spacing: CGFloat = 16

    var body: some View {
        let stats = state.stats
        let palette = Palette(scheme: scheme)
        let heatmapWidth = ((contentWidth - Self.spacing) * 0.6).rounded(.down)

        VStack(alignment: .leading, spacing: 20) {
            HeroCard(stats: stats, palette: palette, animated: !exporting)

            HStack(alignment: .top, spacing: Self.spacing) {
                SpeedCard(stats: stats, typingWPM: state.settings.typingWPM, palette: palette)
                DurationCard(stats: stats, typingWPM: state.settings.typingWPM)
                StreakCard(stats: stats, activeDays: state.activeDays, palette: palette)
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: Self.spacing) {
                ActivityCard(availableWidth: heatmapWidth - ActivityCard.padding * 2, exporting: exporting)
                    .frame(width: heatmapWidth)
                ContextCard(palette: palette)
                    .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 主視覺大卡

private struct HeroCard: View {
    @EnvironmentObject var state: AppState
    let stats: DictationStats
    let palette: Palette
    let animated: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            // 左：累計字數與節省的時間
            VStack(alignment: .leading, spacing: 6) {
                Text("到目前為止，你用說的寫了")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Formatters.number(stats.totalWords))
                        .font(.system(size: 72, weight: .bold))
                        .tracking(-2)
                        .contentTransition(.numericText())
                        .animation(Motion.standard, value: stats.totalWords)
                    Text("字")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        savedBadge
                        savedNote
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        savedBadge
                        savedNote
                    }
                }
                .padding(.top, 14)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            // 右：兩組快捷鍵（口述、直接問）
            VStack(alignment: .leading, spacing: 16) {
                Text("在任何 App 裡")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    // 寬的時候：按鍵一欄、說明一欄，兩列的說明左邊對齊
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                        GridRow {
                            keyCaps(dictationKeys)
                            shortcutText(title: "口述", detail: "按一下開始說，再按一下插入文字")
                        }
                        GridRow {
                            keyCaps(askKeys)
                            shortcutText(title: "直接問", detail: "問問題，或處理選取的文字")
                        }
                    }
                    // 窄的時候：按鍵在上、說明在下
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            keyCaps(dictationKeys)
                            shortcutText(title: "口述", detail: "按一下開始說，再按一下插入文字")
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            keyCaps(askKeys)
                            shortcutText(title: "直接問", detail: "問問題，或處理選取的文字")
                        }
                    }
                }
                WaveformBars(color: palette.accent, animated: animated)
                    .frame(height: 28)
                (Text("錄音中按 ") + Text("Esc").bold() + Text(" 取消。"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(palette.heroAside)
            .overlay(alignment: .leading) {
                Rectangle().fill(palette.heroBorder).frame(width: 1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.hero)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.heroBorder)
        )
    }

    private var savedBadge: some View {
        HStack(spacing: 7) {
            Image(systemName: "timer")
                .font(.system(size: 15, weight: .semibold))
            Text("省下 \(Formatters.duration(stats.timeSaved))")
                .font(.system(size: 16, weight: .semibold))
        }
        .foregroundStyle(palette.badgeText)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.badgeFill))
        .fixedSize()
    }

    private var savedNote: some View {
        Text("和用鍵盤打同樣的字相比")
            .font(.system(size: 15))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func keyCaps(_ keys: [String]) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                BigKeyCap(label: key, palette: palette)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " + "))
    }

    private func shortcutText(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var dictationKeys: [String] {
        state.settings.dictationHotkeys.first?.parts ?? ["—"]
    }

    private var askKeys: [String] {
        state.settings.askHotkeys.first?.parts ?? ["—"]
    }
}

/// 主視覺大卡裡的大顆按鍵。
private struct BigKeyCap: View {
    let label: String
    let palette: Palette

    var body: some View {
        Text(label)
            .font(.system(size: 17, weight: .bold))
            .padding(.horizontal, 13)
            .frame(minWidth: 48, minHeight: 40)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.keyFill)
                    .shadow(color: palette.keyShadow, radius: 0, x: 0, y: 3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.keyBorder)
            )
    }
}

/// 一排會上下伸縮的音波。系統開啟「減少動態效果」或產生圖片時停住不動。
struct WaveformBars: View {
    let color: Color
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 每條的最大高度（點），由左到右。
    static let heights: [CGFloat] = [6, 10, 16, 22, 14, 8, 12, 20, 26, 18, 10, 6, 9, 15, 24, 28, 20, 12, 8, 14, 22, 16, 10, 7, 12, 18, 9, 6]

    var body: some View {
        if animated && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 24)) { context in
                bars(time: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            bars(time: nil)
        }
    }

    private func bars(time: TimeInterval?) -> some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(Self.heights.enumerated()), id: \.offset) { index, height in
                Capsule()
                    .fill(color.opacity(0.45 + 0.55 * height / 28))
                    .frame(width: 4, height: height * scale(index: index, time: time))
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    /// 0.3～1 之間來回；每條的速度與起點錯開，看起來像在收音。
    private func scale(index: Int, time: TimeInterval?) -> CGFloat {
        guard let time else { return 1 }
        let period = 0.8 + Double(index % 5) * 0.13
        let phase = Double(index) * 0.09
        let wave = (sin((time + phase) / period * 2 * .pi) + 1) / 2
        return CGFloat(0.3 + 0.7 * wave)
    }
}

// MARK: - 三張統計卡

private struct SpeedCard: View {
    let stats: DictationStats
    let typingWPM: Double
    let palette: Palette

    private var ratio: Double {
        guard typingWPM > 0 else { return 0 }
        return stats.averageWPM / typingWPM
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardLabel("平均口述速度")
            BigValue(value: "\(Int(stats.averageWPM.rounded()))", unit: "字／分鐘")
                .padding(.top, 8)
            VStack(spacing: 6) {
                bar(label: "口述", fraction: stats.averageWPM > 0 ? min(1, ratio) : 0, color: palette.accent)
                bar(label: "打字", fraction: stats.averageWPM > 0 ? (ratio >= 1 ? 1 / ratio : 1) : 0, color: palette.muted)
            }
            .padding(.top, 12)
            CardNote(note)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 18)
    }

    private var note: String {
        guard stats.averageWPM > 0 else { return "開始口述後，這裡會和打字速度比較。" }
        if ratio >= 1.05 { return String(format: "約打字的 %.1f 倍快", ratio) }
        return "和打字差不多快"
    }

    private func bar(label: String, fraction: Double, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .leading)
            GeometryReader { proxy in
                Capsule()
                    .fill(color)
                    .frame(width: max(0, proxy.size.width * fraction))
            }
            .frame(height: 6)
        }
    }
}

private struct DurationCard: View {
    let stats: DictationStats
    let typingWPM: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardLabel("總口述時間")
            DurationValue(seconds: stats.totalDuration)
                .padding(.top, 8)
            CardNote(note)
                .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 18)
    }

    private var note: String {
        guard stats.totalWords > 0, typingWPM > 0 else { return "還沒有口述紀錄。" }
        let typing = Double(stats.totalWords) / typingWPM * 60
        return "說 \(Formatters.duration(stats.totalDuration))，抵得上打字 \(Formatters.duration(typing))。"
    }
}

private struct StreakCard: View {
    let stats: DictationStats
    let activeDays: Set<Date>
    let palette: Palette

    private static let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

    /// 最近 7 天（最後一格是今天），每天有沒有口述。
    private var lastSevenDays: [(label: String, active: Bool)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let weekday = calendar.component(.weekday, from: day) - 1
            return (Self.weekdayNames[weekday], activeDays.contains(day))
        }
    }

    var body: some View {
        let days = lastSevenDays
        VStack(alignment: .leading, spacing: 0) {
            CardLabel("連續使用")
            BigValue(value: "\(stats.streakDays)", unit: "天")
                .padding(.top, 8)
            HStack(spacing: 5) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(day.active ? palette.accent : palette.empty)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 22)
                        Text(day.label)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("最近 7 天有口述的天數：\(days.filter(\.active).count) 天")
            CardNote("最長連續 \(stats.longestStreak) 天 · 共 \(stats.activeDays) 個活躍日")
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 18)
    }
}

private struct CardLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
    }
}

private struct CardNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 大數字＋小單位，例如「138 字／分鐘」。
private struct BigValue: View {
    let value: String
    let unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value)
                .font(.system(size: 30, weight: .bold))
                .contentTransition(.numericText())
                .animation(Motion.standard, value: value)
            Text(unit)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// 時間：數字大、單位小，例如「3 小時 27 分鐘」。
private struct DurationValue: View {
    let seconds: TimeInterval

    private var parts: [(String, String)] {
        let total = Int(seconds.rounded())
        if total < 60 { return [("\(total)", "秒")] }
        let minutes = total / 60
        if minutes < 60 { return [("\(minutes)", "分鐘")] }
        return [("\(minutes / 60)", "小時"), ("\(minutes % 60)", "分鐘")]
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Text(part.0)
                    .font(.system(size: 30, weight: .bold))
                    .contentTransition(.numericText())
                Text(part.1)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .animation(Motion.standard, value: Int(seconds.rounded()))
    }
}

// MARK: - 活躍度與使用情境

private struct ActivityCard: View {
    @EnvironmentObject var state: AppState
    static let padding: CGFloat = 20
    /// 卡片內可以放熱力圖的寬度。
    let availableWidth: CGFloat
    let exporting: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("活躍度")
                    .font(.system(size: 15, weight: .semibold))
                Text("每天口述的字數")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            HeatmapView(entries: state.history, availableWidth: max(0, availableWidth), showsControls: !exporting)
                // 只有紀錄或寬度變了才重算熱力圖；設定改動造成的重畫直接略過。
                .equatable()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: Self.padding)
    }
}

private struct ContextCard: View {
    @EnvironmentObject var state: AppState
    let palette: Palette

    var body: some View {
        let shares = state.categoryShares
        let total = shares.reduce(0) { $0 + $1.words }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("使用情境")
                    .font(.system(size: 15, weight: .semibold))
                Text("依口述時所在的 App 統計字數")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if shares.isEmpty {
                Text("還沒有資料。開始口述後，這裡會顯示你最常在哪些 App 裡用說的。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .center, spacing: 16) {
                    donut(shares: shares, total: total)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(shares.prefix(5)) { share in
                            legendRow(share)
                        }
                        if shares.count == 1 {
                            Text("在更多 App 裡口述，這裡會顯示各類別的比例。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 20)
    }

    private func donut(shares: [CategoryShare], total: Int) -> some View {
        Chart(shares) { share in
            SectorMark(
                angle: .value("字數", share.words),
                innerRadius: .ratio(0.72),
                angularInset: shares.count > 1 ? 1.5 : 0
            )
            .foregroundStyle(CategoryPieView.color(for: share.category))
        }
        .chartLegend(.hidden)
        .frame(width: 96, height: 96)
        .overlay {
            VStack(spacing: 0) {
                Text(Formatters.compact(total))
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("字")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 56)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shares.map { "\($0.category.displayName) \(Int(($0.fraction * 100).rounded()))%" }.joined(separator: "，"))
    }

    private func legendRow(_ share: CategoryShare) -> some View {
        let color = CategoryPieView.color(for: share.category)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(share.category.displayName)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(Int((share.fraction * 100).rounded()))%")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.empty)
                    Capsule().fill(color).frame(width: proxy.size.width * share.fraction)
                }
            }
            .frame(height: 5)
        }
    }
}
