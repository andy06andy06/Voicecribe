import Charts
import SwiftUI
import VoicecribeCore

/// 依 App 類別的口述字數比例（甜甜圈圖）＋圖例。
struct CategoryPieView: View {
    let shares: [CategoryShare]

    static func color(for category: AppCategory) -> Color {
        switch category {
        case .email: return .blue
        case .chat: return .green
        case .document: return .orange
        case .presentation: return .pink
        case .development: return .purple
        case .aiAssistant: return .teal
        case .browser: return .indigo
        case .other: return .gray
        }
    }

    var body: some View {
        HStack(spacing: 28) {
            Chart(shares) { share in
                SectorMark(
                    angle: .value("字數", share.words),
                    innerRadius: .ratio(0.55),
                    angularInset: 1.5
                )
                .cornerRadius(3)
                .foregroundStyle(Self.color(for: share.category))
            }
            .chartLegend(.hidden)
            .frame(width: 180, height: 180)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(shares) { share in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Self.color(for: share.category))
                            .frame(width: 8, height: 8)
                        Text(share.category.displayName)
                        Spacer(minLength: 16)
                        Text(String(format: "%.1f%%", share.fraction * 100))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
            .frame(maxWidth: 260)
        }
    }
}
