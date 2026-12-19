import SwiftUI
import VoicecribeCore

/// 更新後第一次打開主視窗時的「更新內容」：每一版一段，新的在上面，每條是短標題加一句說明。
struct WhatsNewView: View {
    static let width: CGFloat = 440
    /// 內容超過這個高度時改成捲動。
    private static let maxListHeight: CGFloat = 400

    let releases: [WhatsNew.Release]
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Voicecribe 更新了什麼")
                    .font(.system(size: 20, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 14)

            ScrollView {
                list
                    .padding(.horizontal, 24)
                    .padding(.vertical, 4)
            }
            .frame(height: min(estimatedListHeight, Self.maxListHeight))

            HStack {
                Spacer()
                Button("知道了", action: onClose)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .frame(width: Self.width)
    }

    private var subtitle: String {
        guard let newest = releases.first else { return "" }
        if releases.count == 1 { return "版本 \(newest.version)" }
        return "\(releases.last!.version) 到 \(newest.version)"
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(releases) { release in
                VStack(alignment: .leading, spacing: 10) {
                    // 只有一版時標題下面已經寫了版本號，不再重複
                    if releases.count > 1 {
                        Text(release.version.description)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(release.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "sparkle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 14, weight: .semibold))
                                Text(item.detail)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 清單大約的高度：內容少時不留空白，多時捲動。
    private var estimatedListHeight: CGFloat {
        let items = releases.reduce(0) { $0 + $1.items.count }
        let headers = releases.count > 1 ? releases.count : 0
        let gaps = max(0, releases.count - 1)
        return CGFloat(items) * 50 + CGFloat(headers) * 26 + CGFloat(gaps) * 18 + 8
    }
}
