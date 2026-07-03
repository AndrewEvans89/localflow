import AppKit
import LocalFlowCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let appState = AppState()
    private(set) var controller: DictationController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Enable launch-at-login once on first run (the user asked for the app
        // to always be available); thereafter respect the menu toggle.
        let configuredKey = "launchAtLoginConfigured"
        if !UserDefaults.standard.bool(forKey: configuredKey) {
            LoginItem.setEnabled(true)
            UserDefaults.standard.set(true, forKey: configuredKey)
        }
        appState.launchAtLogin = LoginItem.isEnabled

        let controller = DictationController(appState: appState)
        self.controller = controller
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }
}

struct LocalFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(state: delegate.appState)
        } label: {
            MenuBarLabel(state: delegate.appState)
        }
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var state: AppState

    var body: some View {
        Image(systemName: state.menuBarIcon)
    }
}

private struct MenuContent: View {
    @ObservedObject var state: AppState

    var body: some View {
        Text(state.statusMessage)

        Divider()

        Text("Hold \(state.hotkeyName) to talk • double-tap to lock, tap to stop")

        Divider()

        Text("Speech model: \(state.whisperReady ? "ready" : "not ready")")
        Text("Cleanup model: \(state.llamaReady ? "ready" : "not ready")")

        Divider()

        if !state.micGranted {
            Button("Grant Microphone access…") {
                PermissionsHelper.openMicrophoneSettings()
            }
        }
        if !state.axTrusted {
            Button("Grant Accessibility access…") {
                PermissionsHelper.openAccessibilitySettings()
            }
        }

        Toggle("Launch at Login", isOn: Binding(
            get: { state.launchAtLogin },
            set: { state.launchAtLogin = LoginItem.setEnabled($0) }
        ))

        Button("Open config file") {
            NSWorkspace.shared.activateFileViewerSelecting([Config.configFileURL])
        }

        Divider()

        Button("Quit LocalFlow") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
