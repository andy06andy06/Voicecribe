import Foundation

/// 一段錄好的音訊，交給 STT 使用。
public struct AudioPayload: Sendable, Equatable {
    /// 16-bit PCM、單聲道的 WAV 檔內容。
    public var wavData: Data
    public var sampleRate: Int
    /// 秒數。
    public var duration: TimeInterval

    public init(wavData: Data, sampleRate: Int, duration: TimeInterval) {
        self.wavData = wavData
        self.sampleRate = sampleRate
        self.duration = duration
    }

    /// 由 Float 取樣（-1...1）建立 WAV 音訊。
    public init(samples: [Float], sampleRate: Int) {
        self.wavData = WAVEncoder.encode(samples: samples, sampleRate: sampleRate)
        self.sampleRate = sampleRate
        self.duration = sampleRate > 0 ? Double(samples.count) / Double(sampleRate) : 0
    }
}

/// 把 Float 取樣編成 16-bit PCM 單聲道 WAV。
public enum WAVEncoder {
    public static let headerSize = 44

    public static func encode(samples: [Float], sampleRate: Int) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let blockAlign = channels * bitsPerSample / 8
        let byteRate = UInt32(sampleRate) * UInt32(blockAlign)
        let dataSize = UInt32(samples.count) * UInt32(blockAlign)

        var data = Data(capacity: headerSize + Int(dataSize))
        data.append(contentsOf: Array("RIFF".utf8))
        append(&data, UInt32(36) + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(&data, UInt32(16))          // fmt chunk size
        append(&data, UInt16(1))           // PCM
        append(&data, channels)
        append(&data, UInt32(sampleRate))
        append(&data, byteRate)
        append(&data, blockAlign)
        append(&data, bitsPerSample)
        data.append(contentsOf: Array("data".utf8))
        append(&data, dataSize)

        for sample in samples {
            let clamped = max(-1, min(1, sample.isFinite ? sample : 0))
            append(&data, Int16((clamped * Float(Int16.max)).rounded()))
        }
        return data
    }

    /// 計算一段取樣的 RMS 音量（0...1）。
    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    private static func append<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
