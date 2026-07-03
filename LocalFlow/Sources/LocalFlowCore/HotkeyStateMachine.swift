import Foundation

/// What the host app should do in response to a hotkey event.
public enum HotkeyAction: Equatable {
    case startRecording
    case stopAndProcess
    case cancelRecording
}

/// Pure state machine implementing Wispr-style hotkey semantics:
///
/// - **Hold-to-talk**: press and hold (≥ holdThreshold) records while held;
///   release stops and processes.
/// - **Double-tap to lock**: two quick taps lock hands-free recording;
///   the next tap stops and processes.
/// - A single short tap is treated as accidental and cancels the recording.
///
/// Recording always starts on the first key-down so no speech is lost while
/// the machine decides which gesture this is.
///
/// The machine is clock-agnostic: callers pass monotonic timestamps and must
/// schedule a callback to `timerFired(at:)` whenever `timerDeadline` is set.
public final class HotkeyStateMachine {
    public enum State: Equatable {
        case idle
        /// Key is down; may become hold-to-talk or first tap of a double-tap.
        case pressed(downTime: TimeInterval)
        /// One short tap happened; waiting to see if a second tap arrives.
        case tapPending(upTime: TimeInterval)
        /// Double-tapped: recording hands-free until the next key-down.
        case locked
        /// Stop was triggered by key-down in locked mode; swallow the key-up.
        case lockedStopping
    }

    public private(set) var state: State = .idle
    /// When non-nil, the host must call `timerFired(at:)` at or after this time.
    public private(set) var timerDeadline: TimeInterval?

    public let holdThreshold: TimeInterval
    public let doubleTapWindow: TimeInterval

    public init(holdThreshold: TimeInterval = 0.35, doubleTapWindow: TimeInterval = 0.4) {
        self.holdThreshold = holdThreshold
        self.doubleTapWindow = doubleTapWindow
    }

    public func handleKeyDown(at t: TimeInterval) -> [HotkeyAction] {
        switch state {
        case .idle:
            state = .pressed(downTime: t)
            timerDeadline = nil
            return [.startRecording]
        case .tapPending(let upTime):
            timerDeadline = nil
            if t - upTime <= doubleTapWindow {
                state = .locked
                return [] // recording from the first tap continues, now locked
            } else {
                // Stale tap the timer didn't reap yet; treat as a fresh press.
                state = .pressed(downTime: t)
                return [.cancelRecording, .startRecording]
            }
        case .locked:
            state = .lockedStopping
            return [.stopAndProcess]
        case .pressed, .lockedStopping:
            return [] // key repeat or out-of-order event; ignore
        }
    }

    public func handleKeyUp(at t: TimeInterval) -> [HotkeyAction] {
        switch state {
        case .pressed(let downTime):
            if t - downTime >= holdThreshold {
                state = .idle
                return [.stopAndProcess]
            } else {
                state = .tapPending(upTime: t)
                timerDeadline = t + doubleTapWindow
                return []
            }
        case .lockedStopping:
            state = .idle
            return []
        case .idle, .tapPending, .locked:
            return []
        }
    }

    public func timerFired(at t: TimeInterval) -> [HotkeyAction] {
        guard case .tapPending(let upTime) = state, t - upTime >= doubleTapWindow else {
            return [] // stale timer
        }
        state = .idle
        timerDeadline = nil
        return [.cancelRecording]
    }

    /// Force back to idle (e.g. after a max-duration auto-stop).
    public func reset() {
        state = .idle
        timerDeadline = nil
    }
}
