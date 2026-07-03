import AppKit
import CoreGraphics
import Foundation
import LocalFlowCore

/// Watches the configured modifier key system-wide via a listen-only
/// CGEventTap on flagsChanged. Listen-only taps work once the app is trusted
/// for Accessibility (which text injection needs anyway), so the app requires
/// exactly one privacy grant.
final class HotkeyMonitor {
    var onKeyDown: (() -> Void)?
    var onKeyUp: (() -> Void)?

    private let keyCode: Int64
    private let flagMask: CGEventFlags
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var keyIsDown = false

    init(hotkey: Config.Hotkey) {
        switch hotkey {
        case .rightOption:
            keyCode = 61 // kVK_RightOption
            flagMask = .maskAlternate
        case .rightCommand:
            keyCode = 54 // kVK_RightCommand
            flagMask = .maskCommand
        case .fn:
            keyCode = 63 // kVK_Function
            flagMask = .maskSecondaryFn
        }
    }

    var isActive: Bool { tap != nil }

    /// Creates the event tap. Returns false when the system refuses (i.e. the
    /// app is not yet trusted for Accessibility); safe to call again later.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            monitor.handle(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stopMonitoring() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        runLoopSource = nil
        tap = nil
    }

    private func handle(type: CGEventType, event: CGEvent) {
        // The system disables taps that stall; re-enable immediately.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .flagsChanged,
              event.getIntegerValueField(.keyboardEventKeycode) == keyCode else { return }

        let down = event.flags.contains(flagMask)
        guard down != keyIsDown else { return }
        keyIsDown = down

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            down ? self.onKeyDown?() : self.onKeyUp?()
        }
    }
}
