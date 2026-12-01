import AppKit
import Foundation

/// Full Disk Access is optional. macOS does not expose a supported API for
/// checking the grant, so the app only opens System Settings when the user asks.
enum FullDiskAccess {
    static func openSettings() {
        let settings = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        NSWorkspace.shared.openApplication(
            at: settings,
            configuration: NSWorkspace.OpenConfiguration()
        ) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "Could not open System Settings"
                alert.informativeText = "Open System Settings manually, then choose Privacy & Security → Full Disk Access. Enable MacDirStat there."
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }
}
