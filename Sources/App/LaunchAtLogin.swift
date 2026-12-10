import Foundation
import ServiceManagement

@MainActor
enum LaunchAtLogin {
    private static let configuredKey = "app.launchAtLoginConfigured"

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        UserDefaults.standard.set(true, forKey: configuredKey)
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Snow World: could not change launch at login: \(error.localizedDescription)")
        }
    }

    /// On by default, but only once and only for an installed copy, never for a build folder.
    static func enableOnFirstInstalledLaunch() {
        guard !UserDefaults.standard.bool(forKey: configuredKey),
              Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent == "Applications" else { return }
        set(true)
    }
}
