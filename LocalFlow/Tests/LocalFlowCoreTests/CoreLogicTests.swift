import XCTest
@testable import LocalFlowCore

final class WAVEncoderTests: XCTestCase {
    func testHeaderAndSize() {
        let samples: [Float] = [0.0, 0.5, -0.5, 1.0, -1.0, 2.0, -2.0] // incl. clipping
        let data = WAVEncoder.encodePCM16WAV(samples: samples, sampleRate: 16000)

        XCTAssertEqual(data.count, 44 + samples.count * 2)
        XCTAssertEqual(String(data: data.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: data.subdata(in: 36..<40), encoding: .ascii), "data")

        func u32(_ offset: Int) -> UInt32 {
            data.subdata(in: offset..<offset + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
        }
        func u16(_ offset: Int) -> UInt16 {
            data.subdata(in: offset..<offset + 2).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }.littleEndian
        }
        XCTAssertEqual(u32(24), 16000) // sample rate
        XCTAssertEqual(u16(22), 1) // mono
        XCTAssertEqual(u16(34), 16) // bit depth
        XCTAssertEqual(u32(40), UInt32(samples.count * 2)) // data size

        // Clipped samples stay in Int16 range.
        func s16(_ offset: Int) -> Int16 {
            Int16(bitPattern: data.subdata(in: offset..<offset + 2).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }.littleEndian)
        }
        XCTAssertEqual(s16(44), 0)
        XCTAssertEqual(s16(44 + 5 * 2), 32767) // 2.0 clipped
        XCTAssertEqual(s16(44 + 6 * 2), -32767) // -2.0 clipped
    }

    func testRMS() {
        XCTAssertEqual(WAVEncoder.rms([]), 0)
        XCTAssertEqual(WAVEncoder.rms([0, 0, 0]), 0)
        XCTAssertEqual(WAVEncoder.rms([0.5, -0.5, 0.5, -0.5]), 0.5, accuracy: 0.0001)
    }
}

final class TextSanitizerTests: XCTestCase {
    func testStripsWhisperArtifacts() {
        XCTAssertEqual(TextSanitizer.sanitizeTranscript(" [BLANK_AUDIO] "), "")
        XCTAssertEqual(TextSanitizer.sanitizeTranscript("Hello [MUSIC] world (laughs) again *sighs* ok"),
                       "Hello world again ok")
        XCTAssertEqual(TextSanitizer.sanitizeTranscript("  multiple   spaces\n\nhere "), "multiple spaces here")
    }

    func testAcceptCleanupBasics() {
        let original = "so I think we should move the meeting to Friday you know"
        XCTAssertTrue(TextSanitizer.acceptCleanup(original: original, cleaned: "So I think we should move the meeting to Friday."))
        XCTAssertFalse(TextSanitizer.acceptCleanup(original: original, cleaned: ""))
        XCTAssertFalse(TextSanitizer.acceptCleanup(original: original, cleaned: "   "))
        XCTAssertFalse(TextSanitizer.acceptCleanup(original: original, cleaned: "As an AI, I cannot help with that."))
        XCTAssertFalse(TextSanitizer.acceptCleanup(original: original, cleaned: "```\nSo I think\n```"))
        // Wildly shorter → likely the model summarized or dropped content.
        XCTAssertFalse(TextSanitizer.acceptCleanup(original: original, cleaned: "Meeting."))
        // Wildly longer → the model answered instead of cleaning.
        XCTAssertFalse(TextSanitizer.acceptCleanup(original: original,
                                                   cleaned: String(repeating: "Friday is a great day. ", count: 20)))
    }

    func testAcceptCleanupShortUtterances() {
        XCTAssertTrue(TextSanitizer.acceptCleanup(original: "um hello", cleaned: "Hello."))
        XCTAssertTrue(TextSanitizer.acceptCleanup(original: "yes", cleaned: "Yes."))
    }

    func testStripWrappingQuotes() {
        XCTAssertEqual(TextSanitizer.stripWrappingQuotes("\"Hello there.\""), "Hello there.")
        XCTAssertEqual(TextSanitizer.stripWrappingQuotes("\u{201C}Hello.\u{201D}"), "Hello.")
        // Interior quotes mean the quotes are content — keep them.
        XCTAssertEqual(TextSanitizer.stripWrappingQuotes("\"Hi,\" she said. \"Bye.\""), "\"Hi,\" she said. \"Bye.\"")
        XCTAssertEqual(TextSanitizer.stripWrappingQuotes("No quotes"), "No quotes")
    }

    func testFinalize() {
        XCTAssertEqual(TextSanitizer.finalize("Hello.", appendTrailingSpace: true), "Hello. ")
        XCTAssertEqual(TextSanitizer.finalize("Hello.", appendTrailingSpace: false), "Hello.")
        XCTAssertEqual(TextSanitizer.finalize("   ", appendTrailingSpace: true), "")
    }
}

final class CleanupPromptTests: XCTestCase {
    func testMessageShape() {
        let msgs = CleanupPrompt.messages(for: "um test input")
        XCTAssertEqual(msgs.first?["role"], "system")
        XCTAssertEqual(msgs.last?["role"], "user")
        XCTAssertEqual(msgs.last?["content"], "um test input")
        // system + N few-shot pairs + final user
        XCTAssertEqual(msgs.count, 2 + CleanupPrompt.fewShot.count * 2)
        // Few-shot pairs alternate user/assistant.
        for i in stride(from: 1, to: msgs.count - 1, by: 2) {
            XCTAssertEqual(msgs[i]["role"], "user")
            XCTAssertEqual(msgs[i + 1]["role"], "assistant")
        }
    }

    func testMaxTokensBounds() {
        XCTAssertEqual(CleanupPrompt.maxTokens(forInputChars: 0), 96)
        XCTAssertGreaterThan(CleanupPrompt.maxTokens(forInputChars: 600), 400)
        XCTAssertEqual(CleanupPrompt.maxTokens(forInputChars: 1_000_000), 2048)
    }
}

final class MultipartBodyTests: XCTestCase {
    func testMultipartContainsFieldsAndWav() {
        let wav = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x01]) // "RIFF" + bytes
        let body = TranscriptionClient.multipartBody(boundary: "XYZ", wav: wav)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("--XYZ\r\n"))
        XCTAssertTrue(text.contains("name=\"temperature\""))
        XCTAssertTrue(text.contains("name=\"response_format\""))
        XCTAssertTrue(text.contains("filename=\"audio.wav\""))
        XCTAssertTrue(text.contains("--XYZ--\r\n"))
        XCTAssertNotNil(body.range(of: wav)) // raw WAV bytes present
    }
}

final class ConfigTests: XCTestCase {
    func testPartialJSONFallsBackToDefaults() throws {
        let json = #"{"hotkey": "fn", "llamaPort": 9999}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        XCTAssertEqual(config.hotkey, .fn)
        XCTAssertEqual(config.llamaPort, 9999)
        XCTAssertEqual(config.whisperPort, Config().whisperPort)
        XCTAssertEqual(config.cleanupEnabled, true)
    }

    func testUnknownHotkeyFallsBackToDefault() throws {
        let json = #"{"hotkey": "flux-capacitor"}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        XCTAssertEqual(config.hotkey, Config().hotkey)
    }
}

final class WaveformLevelsTests: XCTestCase {
    func testNormalizeRange() {
        XCTAssertEqual(WaveformLevels.normalize(rms: 0), 0) // silence floor
        XCTAssertEqual(WaveformLevels.normalize(rms: 0.003), 0, accuracy: 0.02) // ~-50 dB
        XCTAssertEqual(WaveformLevels.normalize(rms: 0.3), 1) // ≥ -12 dBFS clamps to 1
        let mid = WaveformLevels.normalize(rms: 0.03) // ~-30 dB, normal speech
        XCTAssertGreaterThan(mid, 0.3)
        XCTAssertLessThan(mid, 0.8)
        // Monotonic: louder never renders smaller.
        XCTAssertLessThan(WaveformLevels.normalize(rms: 0.01), WaveformLevels.normalize(rms: 0.1))
    }

    func testPushKeepsCapAndOrder() {
        var h: [Float] = []
        for i in 1...5 {
            h = WaveformLevels.push(Float(i), into: h, cap: 3)
        }
        XCTAssertEqual(h, [3, 4, 5]) // newest last, oldest dropped
        XCTAssertEqual(WaveformLevels.push(9, into: [], cap: 3), [9])
    }
}
