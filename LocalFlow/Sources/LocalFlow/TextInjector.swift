import AppKit
import CoreGraphics
import Foundation

/// Injects text at the cursor of whatever app is frontmost, via
/// pasteboard-swap + synthetic ⌘V (the same approach Wispr Flow uses):
/// save the pasteboard, set our text, post ⌘V, restore the pasteboard.
/// This is the most app-agnostic insertion path — it works anywhere paste
/// works, for any length and any Unicode.
enum TextInjector {
    @MainActor
    static func inject(_ text: String) async {
        guard !text.isEmpty else { return }

        // If the user is still physically holding the hotkey (or any modifier),
        // a synthetic ⌘V would become ⌘⌥V etc. Wait for keys to clear.
        await waitForModifiersClear(timeout: 1.5)

        let pasteboard = NSPasteboard.general
        let saved = save(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let ourChangeCount = pasteboard.changeCount

        // Give the pasteboard server a beat to propagate before pasting.
        try? await Task.sleep(nanoseconds: 60_000_000)
        postCmdV()

        // Let the target app read the pasteboard, then put the user's
        // clipboard back — unless something else wrote to it meanwhile.
        try? await Task.sleep(nanoseconds: 500_000_000)
        if pasteboard.changeCount == ourChangeCount {
            restore(pasteboard, items: saved)
        }
    }

    private static func waitForModifiersClear(timeout: TimeInterval) async {
        let mask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let flags = CGEventSource.flagsState(.hidSystemState)
            if flags.intersection(mask).isEmpty { return }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    private static func postCmdV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let vKey: CGKeyCode = 9
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Pasteboard preservation (best-effort, all types)

    private static func save(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var entry: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    entry[type] = data
                }
            }
            return entry
        }
    }

    private static func restore(_ pasteboard: NSPasteboard, items: [[NSPasteboard.PasteboardType: Data]]) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}
