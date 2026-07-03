import Foundation

/// App configuration, persisted as JSON at ~/Library/Application Support/LocalFlow/config.json.
/// Missing keys fall back to defaults, so the file can be edited partially.
public struct Config: Codable, Equatable {
    public enum Hotkey: String, Codable {
        case rightOption
        case rightCommand
        case fn

        public var displayName: String {
            switch self {
            case .rightOption: return "Right Option (⌥)"
            case .rightCommand: return "Right Command (⌘)"
            case .fn: return "Fn / Globe"
            }
        }
    }

    public var hotkey: Hotkey = .rightOption
    public var holdThresholdMs: Int = 350
    public var doubleTapWindowMs: Int = 400
    public var maxRecordingSeconds: Int = 120
    public var appendTrailingSpace: Bool = true
    public var cleanupEnabled: Bool = true
    /// On-screen recording indicator (notch island / floating pill).
    public var overlayEnabled: Bool = true
    public var whisperPort: Int = 8752
    public var llamaPort: Int = 8753
    public var whisperModelPath: String = "~/Library/Application Support/LocalFlow/models/ggml-large-v3-turbo-q8_0.bin"
    public var llamaModelPath: String = "~/Library/Application Support/LocalFlow/models/qwen2.5-3b-instruct-q4_k_m.gguf"
    /// Optional overrides; when nil, the app uses the binaries bundled in LocalFlow.app.
    public var whisperServerPath: String?
    public var llamaServerPath: String?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case hotkey, holdThresholdMs, doubleTapWindowMs, maxRecordingSeconds
        case appendTrailingSpace, cleanupEnabled, overlayEnabled, whisperPort, llamaPort
        case whisperModelPath, llamaModelPath, whisperServerPath, llamaServerPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        hotkey = ((try? c.decodeIfPresent(Hotkey.self, forKey: .hotkey)) ?? nil) ?? d.hotkey
        holdThresholdMs = try c.decodeIfPresent(Int.self, forKey: .holdThresholdMs) ?? d.holdThresholdMs
        doubleTapWindowMs = try c.decodeIfPresent(Int.self, forKey: .doubleTapWindowMs) ?? d.doubleTapWindowMs
        maxRecordingSeconds = try c.decodeIfPresent(Int.self, forKey: .maxRecordingSeconds) ?? d.maxRecordingSeconds
        appendTrailingSpace = try c.decodeIfPresent(Bool.self, forKey: .appendTrailingSpace) ?? d.appendTrailingSpace
        cleanupEnabled = try c.decodeIfPresent(Bool.self, forKey: .cleanupEnabled) ?? d.cleanupEnabled
        overlayEnabled = try c.decodeIfPresent(Bool.self, forKey: .overlayEnabled) ?? d.overlayEnabled
        whisperPort = try c.decodeIfPresent(Int.self, forKey: .whisperPort) ?? d.whisperPort
        llamaPort = try c.decodeIfPresent(Int.self, forKey: .llamaPort) ?? d.llamaPort
        whisperModelPath = try c.decodeIfPresent(String.self, forKey: .whisperModelPath) ?? d.whisperModelPath
        llamaModelPath = try c.decodeIfPresent(String.self, forKey: .llamaModelPath) ?? d.llamaModelPath
        whisperServerPath = try c.decodeIfPresent(String.self, forKey: .whisperServerPath)
        llamaServerPath = try c.decodeIfPresent(String.self, forKey: .llamaServerPath)
    }

    // MARK: - Paths

    public static var appSupportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LocalFlow", isDirectory: true)
    }

    public static var configFileURL: URL {
        appSupportDir.appendingPathComponent("config.json")
    }

    public static var logsDir: URL {
        appSupportDir.appendingPathComponent("logs", isDirectory: true)
    }

    public static func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    public var expandedWhisperModelPath: String { Config.expand(whisperModelPath) }
    public var expandedLlamaModelPath: String { Config.expand(llamaModelPath) }

    // MARK: - Load / save

    /// Loads config.json, creating it with defaults if absent. Never throws:
    /// unreadable/corrupt files fall back to defaults (without overwriting the file).
    public static func loadOrCreate() -> Config {
        let fm = FileManager.default
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: configFileURL),
           let config = try? JSONDecoder().decode(Config.self, from: data) {
            return config
        }
        let config = Config()
        if !fm.fileExists(atPath: configFileURL.path) {
            config.save()
        }
        return config
    }

    public func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: Config.configFileURL)
        }
    }
}
