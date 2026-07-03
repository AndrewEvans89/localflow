import AppKit
import Foundation
import LocalFlowCore

/// Wires everything together: hotkey → recorder → pipeline → injection,
/// plus server supervision and permission tracking.
@MainActor
final class DictationController {
    let appState: AppState
    private(set) var config: Config

    private let machine: HotkeyStateMachine
    private var monitor: HotkeyMonitor?
    private let recorder = AudioRecorder()
    private var whisperServer: ManagedServer?
    private var llamaServer: ManagedServer?
    private var pipeline: DictationPipeline

    private var machineTimer: DispatchWorkItem?
    private var maxDurationTimer: DispatchWorkItem?
    private var processingCount = 0
    private var overlay: OverlayController?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(appState: AppState) {
        self.appState = appState
        self.config = Config.loadOrCreate()
        self.machine = HotkeyStateMachine(
            holdThreshold: Double(config.holdThresholdMs) / 1000.0,
            doubleTapWindow: Double(config.doubleTapWindowMs) / 1000.0
        )
        self.pipeline = DictationPipeline(
            whisperPort: config.whisperPort,
            llamaPort: config.llamaPort,
            cleanupEnabled: config.cleanupEnabled,
            appendTrailingSpace: config.appendTrailingSpace
        )
        appState.hotkeyName = config.hotkey.displayName
    }

    func start() {
        if config.overlayEnabled {
            overlay = OverlayController(appState: appState)
        }
        recorder.levelHandler = { [weak appState] rms in
            let level = WaveformLevels.normalize(rms: rms)
            DispatchQueue.main.async { appState?.audioLevel = level }
        }
        Task { await startServers() }
        Task { await requestPermissions() }
        startHotkeyWhenTrusted()
        Task { await healthLoop() }
    }

    func shutdown() {
        monitor?.stopMonitoring()
        whisperServer?.stop()
        llamaServer?.stop()
    }

    // MARK: - Servers

    private func resolveServerExecutable(configOverride: String?, bundledName: String) -> URL? {
        if let override = configOverride {
            let url = URL(fileURLWithPath: Config.expand(override))
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        if let url = Bundle.main.url(forAuxiliaryExecutable: bundledName),
           FileManager.default.isExecutableFile(atPath: url.path) {
            return url
        }
        return nil
    }

    private func startServers() async {
        let fm = FileManager.default

        guard let whisperExec = resolveServerExecutable(configOverride: config.whisperServerPath, bundledName: "whisper-server") else {
            appState.statusMessage = "whisper-server binary not found (set whisperServerPath in config.json)"
            return
        }
        guard fm.fileExists(atPath: config.expandedWhisperModelPath) else {
            appState.statusMessage = "Whisper model missing — run scripts/download_models.sh"
            return
        }
        let whisper = ManagedServer(spec: .init(
            name: "whisper-server",
            executable: whisperExec,
            arguments: [
                "-m", config.expandedWhisperModelPath,
                "--host", "127.0.0.1",
                "--port", String(config.whisperPort),
                "-l", "en",
            ],
            port: config.whisperPort,
            healthPath: "/",
            requireHTTP200: false,
            logFile: Config.logsDir.appendingPathComponent("whisper-server.log")
        ))
        whisperServer = whisper
        // A healthy server already on the port (orphan from a crashed run, or
        // a dev instance) is adopted rather than fought over.
        if await whisper.checkHealth() {
            NSLog("LocalFlow: adopting existing whisper-server on port \(config.whisperPort)")
        } else {
            do {
                try whisper.start()
            } catch {
                appState.statusMessage = "Failed to start whisper-server: \(error.localizedDescription)"
            }
        }

        guard let llamaExec = resolveServerExecutable(configOverride: config.llamaServerPath, bundledName: "llama-server") else {
            appState.statusMessage = "llama-server binary not found (set llamaServerPath in config.json)"
            return
        }
        guard fm.fileExists(atPath: config.expandedLlamaModelPath) else {
            appState.statusMessage = "Cleanup model missing — run scripts/download_models.sh"
            return
        }
        let llama = ManagedServer(spec: .init(
            name: "llama-server",
            executable: llamaExec,
            arguments: [
                "-m", config.expandedLlamaModelPath,
                "--host", "127.0.0.1",
                "--port", String(config.llamaPort),
                "-c", "4096",
                "-ngl", "99",
                "--no-webui",
            ],
            port: config.llamaPort,
            healthPath: "/health",
            requireHTTP200: true,
            logFile: Config.logsDir.appendingPathComponent("llama-server.log")
        ))
        llamaServer = llama
        if await llama.checkHealth() {
            NSLog("LocalFlow: adopting existing llama-server on port \(config.llamaPort)")
        } else {
            do {
                try llama.start()
            } catch {
                appState.statusMessage = "Failed to start llama-server: \(error.localizedDescription)"
            }
        }
    }

    private func healthLoop() async {
        while !Task.isCancelled {
            let whisperOK = await whisperServer?.checkHealth() ?? false
            let llamaOK = await llamaServer?.checkHealth() ?? false
            appState.whisperReady = whisperOK
            appState.llamaReady = llamaOK
            // Permissions can be granted (or revoked) in System Settings at
            // any time; reflect that without requiring a relaunch.
            appState.micGranted = PermissionsHelper.microphoneStatus == .authorized
            appState.axTrusted = PermissionsHelper.isAccessibilityTrusted
            refreshIdleState()
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }

    // MARK: - Permissions

    private func requestPermissions() async {
        appState.micGranted = await PermissionsHelper.requestMicrophone()
        if !PermissionsHelper.isAccessibilityTrusted {
            PermissionsHelper.promptForAccessibility()
        }
        appState.axTrusted = PermissionsHelper.isAccessibilityTrusted
        refreshIdleState()
    }

    /// The event tap can only be created once the app is trusted for
    /// Accessibility; poll until the user grants it.
    private func startHotkeyWhenTrusted() {
        let monitor = HotkeyMonitor(hotkey: config.hotkey)
        monitor.onKeyDown = { [weak self] in
            guard let self else { return }
            self.perform(self.machine.handleKeyDown(at: self.now))
        }
        monitor.onKeyUp = { [weak self] in
            guard let self else { return }
            self.perform(self.machine.handleKeyUp(at: self.now))
        }
        self.monitor = monitor

        Task { [weak self] in
            while let self, !monitor.isActive {
                appState.axTrusted = PermissionsHelper.isAccessibilityTrusted
                if appState.axTrusted, monitor.start() {
                    refreshIdleState()
                    break
                }
                refreshIdleState()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: - Hotkey actions

    private func perform(_ actions: [HotkeyAction]) {
        for action in actions {
            switch action {
            case .startRecording: startRecording()
            case .stopAndProcess: stopAndProcess()
            case .cancelRecording: cancelRecording()
            }
        }
        syncMachineTimer()
    }

    private func syncMachineTimer() {
        machineTimer?.cancel()
        machineTimer = nil
        guard let deadline = machine.timerDeadline else { return }
        let delay = max(0, deadline - now)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.perform(self.machine.timerFired(at: self.now))
        }
        machineTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func startRecording() {
        guard !recorder.isRecording else { return }
        do {
            try recorder.start()
            appState.phase = .recording
            appState.statusMessage = "Recording…"

            maxDurationTimer?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.recorder.isRecording else { return }
                self.machine.reset()
                self.stopAndProcess()
            }
            maxDurationTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(config.maxRecordingSeconds), execute: work)
        } catch {
            machine.reset()
            appState.statusMessage = "Mic error: \(error.localizedDescription)"
            refreshIdleState()
        }
    }

    private func cancelRecording() {
        maxDurationTimer?.cancel()
        recorder.stop()
        appState.statusMessage = "Cancelled (single tap)"
        refreshIdleState()
    }

    private func stopAndProcess() {
        maxDurationTimer?.cancel()
        let samples = recorder.stop()
        let duration = Double(samples.count) / AudioRecorder.sampleRate

        guard duration >= 0.35 else {
            appState.statusMessage = "Too short — discarded"
            refreshIdleState()
            return
        }
        guard WAVEncoder.rms(samples) >= 0.002 else {
            appState.statusMessage = "No speech detected (silence)"
            refreshIdleState()
            return
        }

        processingCount += 1
        appState.phase = .processing
        appState.statusMessage = "Transcribing \(String(format: "%.1f", duration))s…"

        let pipeline = self.pipeline
        Task { [weak self] in
            var status: String
            do {
                let wav = WAVEncoder.encodePCM16WAV(samples: samples)
                let result = try await pipeline.run(wav: wav)
                if result.finalText.isEmpty {
                    status = "Nothing recognized"
                } else {
                    await TextInjector.inject(result.finalText)
                    status = result.usedFallback
                        ? "Inserted raw transcript (cleanup unavailable)"
                        : "Inserted \(result.finalText.trimmingCharacters(in: .whitespaces).count) characters"
                }
            } catch {
                status = "Error: \(error.localizedDescription)"
                NSLog("LocalFlow pipeline error: \(error)")
            }
            guard let self else { return }
            self.processingCount -= 1
            self.appState.statusMessage = status
            self.refreshIdleState()
        }
    }

    private func refreshIdleState() {
        if recorder.isRecording {
            appState.phase = .recording
            return
        }
        if processingCount > 0 {
            appState.phase = .processing
            return
        }
        let hotkeyLive = monitor?.isActive ?? false
        if appState.micGranted, appState.axTrusted, appState.whisperReady, hotkeyLive {
            appState.phase = .idle
            let prefix = appState.statusMessage.hasPrefix("Inserted") || appState.statusMessage.hasPrefix("Cancelled")
                || appState.statusMessage.hasPrefix("Too short") || appState.statusMessage.hasPrefix("No speech")
                || appState.statusMessage.hasPrefix("Nothing") || appState.statusMessage.hasPrefix("Error")
            if !prefix {
                appState.statusMessage = "Ready — hold \(config.hotkey.displayName) to talk"
            }
        } else {
            appState.phase = .disabled
            if !appState.micGranted {
                appState.statusMessage = "Microphone permission needed"
            } else if !appState.axTrusted {
                appState.statusMessage = "Accessibility permission needed"
            } else if !appState.whisperReady {
                appState.statusMessage = "Loading speech model…"
            } else if !hotkeyLive {
                appState.statusMessage = "Starting hotkey listener…"
            }
        }
    }
}
