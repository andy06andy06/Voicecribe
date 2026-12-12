import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 首頁右上角的「分享」：把整個首頁內容畫成一張圖片，可以複製、存成 PNG，或用系統的分享選單傳出去。
struct ShareButton: View {
    @EnvironmentObject var state: AppState
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Label("分享", systemImage: "square.and.arrow.up")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("把首頁的成果做成一張圖片")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            SharePopover(state: state)
        }
    }
}

/// 分享選單：圖片預覽＋複製、儲存、分享。打開時才產生圖片。
private struct SharePopover: View {
    let state: AppState
    @State private var image: NSImage?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("把這頁的成果做成一張圖片")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 160)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1))
            )

            VStack(spacing: 2) {
                ShareMenuRow(title: "複製圖片", systemImage: "doc.on.doc", shortcut: "⌘C") { copy() }
                    .keyboardShortcut("c", modifiers: .command)
                ShareMenuRow(title: "儲存為 PNG…", systemImage: "square.and.arrow.down", shortcut: nil) { save() }
                if let image {
                    ShareLink(
                        item: Image(nsImage: image),
                        preview: SharePreview("Voicecribe 口述成果", image: Image(nsImage: image))
                    ) {
                        ShareMenuLabel(title: "分享到…", systemImage: "square.and.arrow.up", shortcut: "訊息、郵件、AirDrop")
                    }
                    .buttonStyle(ShareMenuButtonStyle())
                }
            }
            .disabled(image == nil)

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
        }
        .padding(12)
        .frame(width: 300)
        .animation(Motion.quick, value: message)
        .task {
            image = ShareSnapshot.render(state: state)
        }
    }

    private func copy() {
        guard let image else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        message = "已複製圖片，可以直接貼到訊息或文件裡。"
    }

    private func save() {
        guard let image, let data = ShareSnapshot.pngData(from: image) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = ShareSnapshot.fileName()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
                message = "已儲存到「\(url.lastPathComponent)」。"
            } catch {
                message = "儲存失敗：\(error.localizedDescription)"
            }
        }
    }
}

private struct ShareMenuRow: View {
    let title: String
    let systemImage: String
    let shortcut: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ShareMenuLabel(title: title, systemImage: systemImage, shortcut: shortcut)
        }
        .buttonStyle(ShareMenuButtonStyle())
    }
}

private struct ShareMenuLabel: View {
    let title: String
    let systemImage: String
    let shortcut: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .frame(width: 18)
            Text(title)
            Spacer(minLength: 8)
            if let shortcut {
                Text(shortcut)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
    }
}

/// 選單列：滑鼠移入時出現淡淡的背景。
private struct ShareMenuButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ShareMenuButtonBody(configuration: configuration)
    }
}

private struct ShareMenuButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.07 : 0)))
            )
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
    }
}

/// 分享出去的圖片：一律用深色，寬 1200 點，以 2 倍解析度輸出。
@MainActor
enum ShareSnapshot {
    static let width: CGFloat = 1200
    static let horizontalPadding: CGFloat = 48

    static func render(state: AppState) -> NSImage? {
        let content = ShareSnapshotView()
            .environmentObject(state)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.nsImage
    }

    static func pngData(from image: NSImage) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = image.size
        return rep.representation(using: .png, properties: [:])
    }

    static func fileName(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return "Voicecribe-成果-\(f.string(from: date)).png"
    }
}

/// 圖片內容：Logo 與標題列，下面是和首頁相同的儀表板（沒有按鈕，音波不動）。
private struct ShareSnapshotView: View {
    @Environment(\.colorScheme) private var scheme

    private var monthText: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy 年 M 月"
        return f.string(from: Date())
    }

    var body: some View {
        let palette = Palette(scheme: scheme)
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                AppGlyph()
                    .frame(width: 44, height: 32)
                Text("Voicecribe")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
                Text("我的口述成果 · \(monthText)")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            HomeDashboard(
                contentWidth: ShareSnapshot.width - ShareSnapshot.horizontalPadding * 2,
                exporting: true
            )
        }
        .padding(.horizontal, ShareSnapshot.horizontalPadding)
        .padding(.vertical, 40)
        .frame(width: ShareSnapshot.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.focusBackground())
        .foregroundStyle(Color.primary)
    }
}
