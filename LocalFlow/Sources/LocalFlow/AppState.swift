import SwiftUI

@MainActor
final class AppState: ObservableObject {
    enum Phase {
        case idle
        case recording
        case processing
        case disabled // permissions missing or servers down
    }

    @Published var phase: Phase = .disabled
    @Published var statusMessage = "Starting…"
    @Published var micGranted = false
    @Published var axTrusted = false
    @Published var whisperReady = false
    @Published var llamaReady = false
    @Published var hotkeyName = ""
    @Published var launchAtLogin = false
    /// Live mic level (0…1) while recording; drives the overlay waveform.
    @Published var audioLevel: Float = 0

    var menuBarIcon: String {
        switch phase {
        case .idle: return "mic"
        case .recording: return "mic.fill"
        case .processing: return "waveform"
        case .disabled: return "mic.slash"
        }
    }
}
