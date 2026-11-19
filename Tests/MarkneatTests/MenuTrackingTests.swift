import AppKit
import Testing

@testable import Markneat

@MainActor
struct MenuTrackingTests {
    /// A menu opening anywhere has the editor's items ask whether they'd act, and its closing stops them, so a shortcut
    /// pressed afterwards finds its item on wherever the view has the keyboard.
    @Test
    func followsMenusOpeningAndClosing() {
        let tracking = MenuTracking()
        let menu = NSMenu(title: "Test")
        #expect(!tracking.isTracking)
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        #expect(tracking.isTracking)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        #expect(!tracking.isTracking)
    }
}
