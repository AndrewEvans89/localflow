import Foundation

/// The audio → transcript → cleanup pipeline, shared verbatim by the menu-bar
/// app and the `LocalFlow pipeline` CLI used for end-to-end testing.
public struct DictationPipeline {
    public struct Result {
        public let rawTranscript: String
        public let cleaned: String?
        /// True when the LLM output failed validation and we fell back to raw.
        public let usedFallback: Bool
        /// Text as it would be injected at the cursor.
        public let finalText: String
    }

    public let transcription: TranscriptionClient
    public let cleanup: CleanupClient
    public let cleanupEnabled: Bool
    public let appendTrailingSpace: Bool

    public init(whisperPort: Int, llamaPort: Int, cleanupEnabled: Bool, appendTrailingSpace: Bool) {
        self.transcription = TranscriptionClient(port: whisperPort)
        self.cleanup = CleanupClient(port: llamaPort)
        self.cleanupEnabled = cleanupEnabled
        self.appendTrailingSpace = appendTrailingSpace
    }

    /// Runs the full pipeline on a 16 kHz mono PCM16 WAV.
    /// Throws only if transcription fails; cleanup failures fall back to the
    /// raw transcript so the user's words are never lost.
    public func run(wav: Data) async throws -> Result {
        let raw = try await transcription.transcribe(wav: wav)
        let transcript = TextSanitizer.sanitizeTranscript(raw)
        guard !transcript.isEmpty else {
            return Result(rawTranscript: transcript, cleaned: nil, usedFallback: false, finalText: "")
        }

        var finalBody = transcript
        var cleanedOut: String?
        var usedFallback = false

        if cleanupEnabled {
            if let llmOutput = try? await cleanup.cleanup(transcript: transcript) {
                let candidate = TextSanitizer.stripWrappingQuotes(llmOutput)
                if TextSanitizer.acceptCleanup(original: transcript, cleaned: candidate) {
                    finalBody = candidate
                    cleanedOut = candidate
                } else {
                    usedFallback = true
                }
            } else {
                usedFallback = true
            }
        }

        let finalText = TextSanitizer.finalize(finalBody, appendTrailingSpace: appendTrailingSpace)
        return Result(rawTranscript: transcript, cleaned: cleanedOut, usedFallback: usedFallback, finalText: finalText)
    }
}
