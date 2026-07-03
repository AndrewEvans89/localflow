import Foundation
import ServiceManagement

/// Wraps SMAppService.mainApp — the modern (macOS 13+) way to register the app
/// itself as a login item so it starts automatically when the user logs in.
/// No helper bundle or entitlement is required; the item appears under
/// System Settings → General → Login Items.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Reconciles the registration to `enabled`, then returns the resulting
    /// state (re-read from the system, so the UI reflects reality even if the
    /// change was rejected — e.g. the user disabled it in System Settings).
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            let status = SMAppService.mainApp.status
            if enabled, status != .enabled {
                try SMAppService.mainApp.register()
            } else if !enabled, status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("LocalFlow: could not update Launch at Login: \(error.localizedDescription)")
        }
        return isEnabled
    }
}
