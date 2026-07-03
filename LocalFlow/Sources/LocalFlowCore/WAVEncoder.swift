import Foundation

/// Encodes Float32 mono samples as a 16-bit PCM WAV file in memory —
/// the exact format whisper-server expects with no server-side conversion.
public enum WAVEncoder {
    public static func encodePCM16WAV(samples: [Float], sampleRate: Int = 16000) -> Data {
        let dataSize = samples.count * 2
        var data = Data(capacity: 44 + dataSize)

        func appendUInt32(_ v: UInt32) {
            withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ v: UInt16) {
            withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: Array("RIFF".utf8))
        appendUInt32(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))

        data.append(contentsOf: Array("fmt ".utf8))
        appendUInt32(16)
        appendUInt16(1) // PCM
        appendUInt16(1) // mono
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2)) // byte rate
        appendUInt16(2) // block align
        appendUInt16(16) // bits per sample

        data.append(contentsOf: Array("data".utf8))
        appendUInt32(UInt32(dataSize))

        var pcm = [Int16](repeating: 0, count: samples.count)
        for (i, s) in samples.enumerated() {
            let clamped = max(-1.0, min(1.0, s))
            pcm[i] = Int16(clamped * 32767.0)
        }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }

        return data
    }

    /// Root-mean-square level of the samples; used as a silence gate so we
    /// never send dead air to the pipeline (whisper hallucinates on silence).
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Double = 0
        for s in samples { sum += Double(s) * Double(s) }
        return Float((sum / Double(samples.count)).squareRoot())
    }
}
