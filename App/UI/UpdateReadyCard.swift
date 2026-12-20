import SwiftUI

/// 新版下載好之後，顯示在主視窗右下角的小卡片：按「立即更新」就安裝並重新開啟。
/// macOS 26 是 Liquid Glass 外框。
/// 沒有關閉按鈕；裝好（或下載的新版失效）之前都會留著。
struct UpdateReadyCard: View {
    @EnvironmentObject var updater: AutoUpdater
    @Environment(\.colorScheme) private var colorScheme

    private var palette: Palette { Palette(scheme: colorScheme) }
    private var version: String { updater.availableVersion?.description ?? "" }

    private var detail: String {
        if updater.phase == .installing { return "完成後會自動重新開啟。" }
        if updater.installRequested { return "口述或回答結束後就會安裝並重新開啟。" }
        return "可以安裝並重新開啟了。"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("新版 \(version) 已下載")
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if updater.phase == .installing {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("立即更新") { updater.installNow() }
                    .buttonStyle(.borderedProminent)
                    .disabled(updater.installRequested)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 340)
        .modifier(CardChrome(palette: palette, colorScheme: colorScheme))
        .accessibilityElement(children: .contain)
    }
}

/// 卡片外框：macOS 26 用 Liquid Glass，之前的系統用不透明卡片加邊框和陰影。
private struct CardChrome: ViewModifier {
    let palette: Palette
    let colorScheme: ColorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(palette.hero, in: shape)
                .overlay(shape.strokeBorder(palette.heroBorder))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.12), radius: 16, y: 6)
        }
    }
}
