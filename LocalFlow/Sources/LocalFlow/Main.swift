import AppKit
import Foundation
import LocalFlowCore

/// Entry point. `LocalFlow pipeline --wav <file>` runs the exact production
/// pipeline (same clients, prompt, and guards as the app) headlessly so the
/// audio → transcript → cleanup path is testable without the GUI, microphone,
/// or any macOS permissions. `LocalFlow overlay-demo` previews the on-screen
/// recording animation with synthetic audio levels (no mic needed). Any other
/// invocation launches the menu-bar app.
@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.count > 1, args[1] == "pipeline" {
            runPipelineCLI(Array(args.dropFirst(2)))
            return
        }
        if args.count > 1, args[1] == "overlay-demo" {
            runOverlayDemo()
            return
        }
        LocalFlowApp.main()
    }

    /// Shows the notch island for ~10 s: 5 s fake-waveform "recording",
    /// 4 s "processing" shimmer, then slide-out and exit.
    private static func runOverlayDemo() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)

            let state = AppState()
            let overlay = OverlayController(appState: state)
            state.phase = .recording

            var t = 0.0
            let timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                t += 0.08
                // Speech-ish envelope: slow syllable swell + jitter.
                let envelope = max(0, sin(t * 2.1)) * 0.55
                let level = Float(min(1, envelope + Double.random(in: 0...0.35)))
                Task { @MainActor in state.audioLevel = level }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                Task { @MainActor in state.phase = .processing }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                Task { @MainActor in state.phase = .idle }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.5) {
                timer.invalidate()
                _ = overlay // keep alive for the app's lifetime
                exit(0)
            }
            app.run()
        }
    }

    private static func runPipelineCLI(_ args: [String]) {
        var wavPath: String?
        var whisperPort = 8752
        var llamaPort = 8753
        var cleanupEnabled = true

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--wav":
                i += 1; wavPath = i < args.count ? args[i] : nil
            case "--whisper-port":
                i += 1; whisperPort = i < args.count ? Int(args[i]) ?? whisperPort : whisperPort
            case "--llama-port":
                i += 1; llamaPort = i < args.count ? Int(args[i]) ?? llamaPort : llamaPort
            case "--no-cleanup":
                cleanupEnabled = false
            default:
                FileHandle.standardError.write(Data("Unknown argument: \(args[i])\n".utf8))
                exit(2)
            }
            i += 1
        }

        guard let wavPath, let wav = FileManager.default.contents(atPath: wavPath) else {
            FileHandle.standardError.write(Data("Usage: LocalFlow pipeline --wav <file.wav> [--whisper-port N] [--llama-port N] [--no-cleanup]\n".utf8))
            exit(2)
        }

        let pipeline = DictationPipeline(
            whisperPort: whisperPort,
            llamaPort: llamaPort,
            cleanupEnabled: cleanupEnabled,
            appendTrailingSpace: false
        )

        let semaphore = DispatchSemaphore(value: 0)
        Task {
            do {
                let result = try await pipeline.run(wav: wav)
                let out: [String: Any] = [
                    "raw": result.rawTranscript,
                    "cleaned": result.cleaned ?? NSNull(),
                    "usedFallback": result.usedFallback,
                    "final": result.finalText,
                ]
                let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
                print(String(data: data, encoding: .utf8)!)
            } catch {
                FileHandle.standardError.write(Data("Pipeline failed: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
            semaphore.signal()
        }
        semaphore.wait()
        exit(0)
    }
}
