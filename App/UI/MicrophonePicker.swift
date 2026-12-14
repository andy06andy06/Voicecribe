import AVFoundation
import Combine
import SwiftUI
import VoicecribeCore

/// 即時麥克風音量：只開一個麥克風，只算音量，不保存聲音。
final class MicLevelMonitor: ObservableObject {
    /// 音量（0...1）。
    @Published private(set) var level: Float = 0

    private var engine: AVAudioEngine?

    /// 開始監聽。deviceUID 為 nil 時使用系統預設麥克風。沒有麥克風權限時什麼都不做。
    func start(deviceUID: String?) {
        stop()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        if let uid = deviceUID {
            try? AudioDevices.select(uid, on: input)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let chunk = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            // 和錄音時的波形用同一個換算，人聲大約落在 0.3~0.8。
            let value = min(1, sqrt(WAVEncoder.rms(chunk)) * 2.2)
            DispatchQueue.main.async { self?.push(value) }
        }
        engine.prepare()
        do {
            try engine.start()
            self.engine = engine
        } catch {
            input.removeTap(onBus: 0)
        }
    }

    func stop() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        level = 0
    }

    /// 聲音變大時立刻跟上，變小時慢慢降下來，音量條才不會一直閃。
    private func push(_ value: Float) {
        level = max(value, level * 0.82)
    }

    deinit {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
    }
}

/// 六條直條的音量表。
struct LevelBars: View {
    let level: Float
    var bars = 6

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<bars, id: \.self) { index in
                let threshold = Float(index) / Float(bars) * 0.9 + 0.05
                Capsule()
                    .fill(Color.accentColor.opacity(level >= threshold ? 1 : 0.22))
                    .frame(width: 4, height: 18)
            }
        }
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}

/// 設定列右邊的按鈕：顯示目前的麥克風，按一下打開選單。
struct MicrophoneRowButton: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: SettingsFont.controlWidth, alignment: .trailing)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.08 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityLabel("麥克風：\(title)")
        .accessibilityHint("打開麥克風選單")
    }
}

/// 麥克風選單：「自動偵測」加上實體麥克風，選中的那個旁邊即時顯示音量。
struct MicrophonePickerSheet: View {
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var monitor = MicLevelMonitor()
    @State private var devices: [AudioInputDevice] = []
    @State private var defaultDevice: AudioInputDevice?
    @State private var authorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

    /// 插拔麥克風或改了系統預設時，清單跟著更新。
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("麥克風")
                        .font(.system(size: 20, weight: .bold))
                    Text("選擇能收到你聲音的麥克風。如果音量條沒有跳動，請換一個試試。")
                        .font(.system(size: SettingsFont.body))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("關閉")
            }
            .padding(24)

            Divider()

            ScrollView {
                VStack(spacing: 10) {
                    MicrophoneOption(
                        title: defaultDevice.map { "自動偵測（\($0.name)）" } ?? "自動偵測",
                        subtitle: "使用系統預設麥克風",
                        selected: selection == nil,
                        level: monitor.level,
                        showsLevel: authorized
                    ) { choose(nil) }
                    ForEach(devices) { device in
                        MicrophoneOption(
                            title: device.name,
                            subtitle: device.kindLabel,
                            selected: selection == device.uid,
                            level: monitor.level,
                            showsLevel: authorized
                        ) { choose(device.uid) }
                    }
                }
                .padding(24)
            }
            .frame(maxHeight: 380)

            if !authorized {
                Text("需要麥克風權限才能顯示音量。請到「系統設定 › 隱私權與安全性 › 麥克風」允許 Voicecribe。")
                    .font(.system(size: SettingsFont.detail))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
            }
        }
        .frame(width: 480)
        .font(.system(size: SettingsFont.body))
        .onAppear {
            reload()
            monitor.start(deviceUID: selection)
        }
        .onDisappear { monitor.stop() }
        .onReceive(refresh) { _ in reload() }
    }

    private func choose(_ uid: String?) {
        guard uid != selection else { return }
        selection = uid
        monitor.start(deviceUID: uid)
    }

    private func reload() {
        let all = AudioDevices.inputDevices()
        // 只列實體麥克風；之前選的如果是虛擬裝置，照樣列出來，使用者才看得到目前用的是哪一個。
        let list = all.filter { $0.isPhysical || $0.uid == selection }
        if list != devices { devices = list }

        let newDefault = AudioDevices.defaultInputDevice()
        let defaultChanged = newDefault?.uid != defaultDevice?.uid
        defaultDevice = newDefault
        // 自動偵測時，系統預設換了就改聽新的那個。
        if defaultChanged && selection == nil {
            monitor.start(deviceUID: nil)
        }

        let nowAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if nowAuthorized != authorized {
            authorized = nowAuthorized
            if nowAuthorized { monitor.start(deviceUID: selection) }
        }
    }
}

/// 選單裡的一張麥克風卡片。
private struct MicrophoneOption: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let level: Float
    let showsLevel: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(.system(size: SettingsFont.detail))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if selected && showsLevel {
                    LevelBars(level: level)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(hovering && !selected ? 0.06 : 0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? Color.primary.opacity(0.85) : Color.primary.opacity(0.12),
                        lineWidth: selected ? 1.5 : 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.quick, value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
