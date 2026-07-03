import Foundation

/// Guards and cleanup around both pipeline stages. The rule everywhere:
/// when in doubt, prefer the speaker's raw words over losing or mangling them.
public enum TextSanitizer {
    /// Strips whisper non-speech annotations like [BLANK_AUDIO], (upbeat music),
    /// *sighs* and collapses whitespace.
    public static func sanitizeTranscript(_ raw: String) -> String {
        var text = raw
        for pattern in ["\\[[^\\]]*\\]", "\\([^)]*\\)", "\\*[^*]*\\*"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Decides whether the LLM's cleanup output is trustworthy enough to use
    /// instead of the raw transcript. Rejects empty output, refusals,
    /// markdown wrappers, and outputs whose length is wildly off the input's.
    public static func acceptCleanup(original: String, cleaned: String) -> Bool {
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let lower = trimmed.lowercased()
        let refusalMarkers = ["as an ai", "i cannot", "i can't assist", "language model", "```"]
        if refusalMarkers.contains(where: { lower.contains($0) }) { return false }

        let ol = original.count
        let cl = trimmed.count
        if ol <= 30 {
            // Very short utterances: cleanup shouldn't balloon them.
            return cl <= ol + 60
        }
        return cl >= ol / 4 && cl <= ol * 2
    }

    /// LLMs sometimes wrap the whole answer in quotes; strip one balanced pair.
    public static func stripWrappingQuotes(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(Character, Character)] = [("\"", "\""), ("\u{201C}", "\u{201D}"), ("'", "'")]
        for (open, close) in pairs {
            if trimmed.count > 2, trimmed.first == open, trimmed.last == close {
                let inner = String(trimmed.dropFirst().dropLast())
                // Only strip when the quotes wrap the WHOLE text (no closing
                // quote earlier inside, e.g. dictated dialogue).
                if !inner.contains(close) {
                    return inner.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return trimmed
    }

    /// Final formatting before injection.
    public static func finalize(_ text: String, appendTrailingSpace: Bool) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return appendTrailingSpace ? trimmed + " " : trimmed
    }
}
