import AVFoundation
import CoreAudio
import Foundation
import VoicecribeCore

enum AudioRecorderError: LocalizedError {
    case noInput
    case converterUnavailable
    case engineStart(Error)
    case deviceSelection(OSStatus)

    var errorDescription: String? {
        switch self {
        case .noInput: return "找不到麥克風。請確認麥克風已連接。"
        case .converterUnavailable: return "無法建立音訊格式轉換器。"
        case .engineStart(let error): return "無法開始錄音：\(error.localizedDescription)"
        case .deviceSelection(let status): return "無法切換麥克風（錯誤碼 \(status)）。"
        }
    }
}

/// 用 AVAudioEngine 錄音，轉成 16 kHz 單聲道，並即時回報音量。
///
/// 建立、啟動、停止和釋放錄音引擎都在自己的佇列（`Voicecribe.AudioRecorder`）上做，不在主執行緒：
/// AirPods 這類藍牙耳機的麥克風一打開或放掉，耳機就要在「聽音樂」和「通話」兩種模式之間切換，
/// 切換期間這些動作可能卡住一兩秒，放在主執行緒上整個畫面會跟著凍住。
/// `start` 和 `stop` 在主執行緒呼叫，都會馬上回來；錄到的聲音由 `lock` 保護。
final class AudioRecorder {
    static let sampleRate: Double = 16_000

    /// 音量（0...1），在主執行緒呼叫。
    var onLevel: (Float) -> Void = { _ in }
    /// 一開始就打不開麥克風（例如找不到麥克風），在主執行緒呼叫。
    var onStartFailed: (Error) -> Void = { _ in }
    /// 錄音途中麥克風斷線，而且接不回來。附上已經錄到的音訊，在主執行緒呼叫。
    var onInterrupted: (AudioPayload, Error) -> Void = { _, _ in }

    /// 一次錄音最多重新連接這麼多次，避免裝置一直變動時沒完沒了。
    private static let maxReconnects = 5

    private let queue = DispatchQueue(label: "Voicecribe.AudioRecorder", qos: .userInitiated)

    // MARK: 只在主執行緒讀寫

    /// 目前這次錄音的編號，每次 `start` 加一。
    private var session = 0
    private(set) var isRecording = false

    // MARK: 只在 queue 上讀寫

    private var engine: AVAudioEngine?
    private var configurationObserver: NSObjectProtocol?
    private var deviceUID: String?
    private var reconnects = 0

    // MARK: 只在持有 lock 時讀寫（錄音引擎的執行緒、queue 和主執行緒都會用到）

    private let lock = NSLock()
    private var samples: [Float] = []
    /// 現在要收聲音的錄音編號，0 代表沒有在錄。錄音引擎送來的聲音，編號對得上才收下。
    private var liveSession = 0

    /// 開始錄音，馬上回來；打不開麥克風時之後會呼叫 `onStartFailed`。deviceUID 為 nil 時使用系統預設麥克風。
    func start(deviceUID: String?) {
        _ = stop()
        session &+= 1
        let id = session
        isRecording = true

        lock.lock()
        samples = []
        samples.reserveCapacity(Int(Self.sampleRate) * 60)
        liveSession = id
        lock.unlock()

        queue.async { [self] in
            self.deviceUID = deviceUID
            reconnects = 0
            // 排隊等的時候可能已經按了停止
            guard isLive(id) else { return }
            do {
                try startEngine(session: id)
            } catch {
                AppLog.error("開始錄音失敗：\(error.localizedDescription)")
                DispatchQueue.main.async { [self] in
                    guard session == id, isRecording else { return }
                    _ = stop()
                    onStartFailed(error)
                }
            }
        }
    }

    /// 停止錄音並回傳錄到的音訊，馬上回來（錄音引擎在背景停下）；沒有在錄音時回傳 nil。
    func stop() -> AudioPayload? {
        guard isRecording else { return nil }
        isRecording = false

        lock.lock()
        let recorded = samples
        samples = []
        liveSession = 0
        lock.unlock()

        queue.async { [self] in tearDownEngine() }
        return AudioPayload(samples: recorded, sampleRate: Int(Self.sampleRate))
    }

    /// 在 queue 上執行：建立並啟動錄音引擎，錄到的聲音接在 `samples` 後面。
    private func startEngine(session id: Int) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode

        if let uid = deviceUID {
            try AudioDevices.select(uid, on: input)
        }

        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { throw AudioRecorderError.noInput }
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioRecorderError.converterUnavailable
        }

        let ratio = Self.sampleRate / inputFormat.sampleRate
        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

            var consumed = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if consumed {
                    status.pointee = .noDataNow
                    return nil
                }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let channel = output.floatChannelData?[0] else { return }

            let chunk = UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
            self.lock.lock()
            let live = self.liveSession == id
            if live { self.samples.append(contentsOf: chunk) }
            self.lock.unlock()
            guard live else { return }

            // 人聲 RMS 通常在 0.01~0.2，放大後再壓到 0...1 讓波形比較明顯。
            let rms = WAVEncoder.rms(chunk)
            let level = min(1, sqrt(rms) * 2.2)
            DispatchQueue.main.async { self.onLevel(level) }
        }
        self.engine = engine

        // 啟動前就要開始聽：藍牙耳機切換到通話模式常發生在剛啟動的時候。
        // 通知可能在引擎自己的執行緒上送出，那時不能動引擎，所以一律排到 queue 再處理
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self, weak engine] _ in
            self?.queue.async { self?.reconnect(after: engine, session: id) }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            tearDownEngine()
            throw AudioRecorderError.engineStart(error)
        }
    }

    /// 在 queue 上執行。音訊裝置改變時（拔掉麥克風、藍牙耳機切換模式），引擎會自己停下來。
    /// 用現在的裝置重新開始錄，前面錄到的留著；接不回來才通知外面。
    private func reconnect(after changed: AVAudioEngine?, session id: Int) {
        guard let engine, engine === changed, isLive(id) else { return }
        guard !engine.isRunning else {
            AppLog.info("錄音途中音訊裝置設定改變，錄音照常進行")
            return
        }
        tearDownEngine()
        do {
            guard reconnects < Self.maxReconnects else { throw AudioRecorderError.noInput }
            reconnects += 1
            try startEngine(session: id)
            AppLog.info("錄音途中音訊裝置改變，已重新連接麥克風")
        } catch {
            AppLog.error("錄音途中音訊裝置改變，無法重新連接：\(error.localizedDescription)")
            DispatchQueue.main.async { [self] in
                guard session == id, let audio = stop() else { return }
                onInterrupted(audio, error)
            }
        }
    }

    /// 在 queue 上執行。引擎最後一次被釋放也在這裡，不在主執行緒。
    private func tearDownEngine() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    private func isLive(_ id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return liveSession == id
    }
}

struct AudioInputDevice: Identifiable, Hashable {
    var id: String { uid }
    let deviceID: AudioDeviceID
    let uid: String
    let name: String
    /// 連接方式（kAudioDeviceTransportType…）。
    var transportType: UInt32 = 0

    /// 實體麥克風：內建、USB、藍牙、iPhone 等。虛擬裝置（Zoom、Teams、BlackHole）與聚集裝置不算。
    var isPhysical: Bool {
        AudioDevices.physicalTransportTypes.contains(transportType)
    }

    /// 給使用者看的連接方式，例如「內建」「USB」「藍牙」。
    var kindLabel: String {
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: return "內建"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "藍牙"
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless: return "iPhone"
        default: return "外接"
        }
    }
}

/// 列出系統的輸入裝置（麥克風）。
enum AudioDevices {
    static func inputDevices() -> [AudioInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids.compactMap { id in
            guard hasInputChannels(id),
                  let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(id, kAudioObjectPropertyName) else { return nil }
            return AudioInputDevice(
                deviceID: id,
                uid: uid,
                name: name,
                transportType: uint32Property(id, kAudioDevicePropertyTransportType) ?? 0
            )
        }
    }

    /// 算是實體麥克風的連接方式。
    static let physicalTransportTypes: Set<UInt32> = [
        kAudioDeviceTransportTypeBuiltIn,
        kAudioDeviceTransportTypeUSB,
        kAudioDeviceTransportTypeBluetooth,
        kAudioDeviceTransportTypeBluetoothLE,
        kAudioDeviceTransportTypeFireWire,
        kAudioDeviceTransportTypeThunderbolt,
        kAudioDeviceTransportTypePCI,
        kAudioDeviceTransportTypeHDMI,
        kAudioDeviceTransportTypeDisplayPort,
        kAudioDeviceTransportTypeContinuityCaptureWired,
        kAudioDeviceTransportTypeContinuityCaptureWireless
    ]

    /// 系統目前的預設輸入裝置。
    static func defaultInputDevice() -> AudioInputDevice? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return inputDevices().first { $0.deviceID == id }
    }

    /// 讓 AVAudioEngine 的輸入改用指定的麥克風；找不到這個裝置時維持系統預設。
    static func select(_ uid: String, on input: AVAudioInputNode) throws {
        guard let deviceID = deviceID(forUID: uid), let unit = input.audioUnit else { return }
        var id = deviceID
        let status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &id,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        if status != noErr { throw AudioRecorderError.deviceSelection(status) }
    }

    private static func uint32Property(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        inputDevices().first { $0.uid == uid }?.deviceID
    }

    private static func hasInputChannels(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func stringProperty(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
