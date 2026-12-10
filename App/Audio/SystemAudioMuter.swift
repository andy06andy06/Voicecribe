import CoreAudio
import Foundation

/// 聽寫期間把系統的預設輸出裝置靜音，結束後還原成原本的狀態。
/// 有些輸出裝置（例如部分 HDMI、藍牙裝置）不支援靜音，這時什麼都不做。
final class SystemAudioMuter {
    private var mutedDevice: AudioDeviceID?

    var isMuting: Bool { mutedDevice != nil }

    func mute() {
        guard mutedDevice == nil, let device = Self.defaultOutputDevice() else { return }
        // 原本就是靜音的話不用處理，也不用在結束時還原。
        guard let current = Self.muteValue(device), current == 0 else { return }
        if Self.setMute(device, 1) {
            mutedDevice = device
        }
    }

    func restore() {
        guard let device = mutedDevice else { return }
        _ = Self.setMute(device, 0)
        mutedDevice = nil
    }

    private static func muteAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private static func muteValue(_ device: AudioDeviceID) -> UInt32? {
        var address = muteAddress()
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func setMute(_ device: AudioDeviceID, _ value: UInt32) -> Bool {
        var address = muteAddress()
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        var newValue = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &newValue) == noErr
    }
}
