import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Markneat keeps running with no windows, like other multi-window Mac apps; the Dock icon reopens one.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
