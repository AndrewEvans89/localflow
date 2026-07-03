import Foundation

/// Converts raw microphone RMS into 0…1 levels for the on-screen waveform,
/// and maintains the scrolling history the bars render from.
public enum WaveformLevels {
    /// Perceptual (dB-based) normalization: silence (≤ -50 dBFS) → 0,
    /// loud speech (≥ -12 dBFS) → 1.
    public static func normalize(rms: Float) -> Float {
        let db = 20 * log10(max(rms, 1e-6))
        return min(1, max(0, (db + 50) / 38))
    }

    /// Appends a level to a fixed-capacity scrolling history (newest last).
    public static func push(_ level: Float, into history: [Float], cap: Int) -> [Float] {
        var h = history
        h.append(level)
        if h.count > cap {
            h.removeFirst(h.count - cap)
        }
        return h
    }
}
