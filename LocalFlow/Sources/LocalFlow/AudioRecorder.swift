import AVFoundation
import Foundation

/// Captures microphone audio and resamples it to 16 kHz mono Float32
/// (whisper's native input format). Samples accumulate in memory; a dictation
/// utterance is small (16 kHz mono ≈ 64 KB/s, so 2 min ≈ 7.7 MB).
final class AudioRecorder {
    enum RecorderError: Error, LocalizedError {
        case noInput
        var errorDescription: String? {
            "No usable microphone input (is mic permission granted?)"
        }
    }

    static let sampleRate = 16000.0

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var isRecording = false

    /// Called on the audio thread with the RMS of each captured chunk
    /// (~12 times/second); used for the on-screen level meter.
    var levelHandler: ((Float) -> Void)?

    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sampleRate,
        channels: 1,
        interleaved: false
    )!

    func start() throws {
        guard !isRecording else { return }
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()

        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        // Sample rate is 0 when there is no input device / no permission.
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw RecorderError.noInput
        }
        converter = AVAudioConverter(from: inputFormat, to: targetFormat)

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        engine.prepare()
        try engine.start()
        isRecording = true
    }

    /// Stops capture and returns everything recorded (16 kHz mono Float32).
    @discardableResult
    func stop() -> [Float] {
        guard isRecording else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        flushConverter()
        converter = nil
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    var currentDuration: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return Double(samples.count) / Self.sampleRate
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = Self.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        appendConverted(out)
    }

    /// Drain whatever the resampler still buffers (a few ms of tail audio).
    private func flushConverter() {
        guard let converter else { return }
        let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 4096)!
        var error: NSError?
        converter.convert(to: out, error: &error) { _, outStatus in
            outStatus.pointee = .endOfStream
            return nil
        }
        appendConverted(out)
    }

    private func appendConverted(_ out: AVAudioPCMBuffer) {
        guard out.frameLength > 0, let channel = out.floatChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: channel, count: Int(out.frameLength))
        lock.lock()
        samples.append(contentsOf: chunk)
        lock.unlock()
        if let levelHandler {
            var sum: Double = 0
            for s in chunk { sum += Double(s) * Double(s) }
            levelHandler(Float((sum / Double(chunk.count)).squareRoot()))
        }
    }
}
