import AppKit
import Observation

/// Whether a menu is open. While one is, the Format and Insert menus, Edit ▸ Select Block, and the toolbar's menus ask
/// the rendered view which of their items would act (`MenuCommand.isValid(in:)`), as AppKit asks a context menu's.
///
/// Asked whenever the selection moved, they'd read the selected blocks on every keystroke; asked as a menu opens, they
/// cost nothing while typing, and SwiftUI updates a menu's items before it shows. A shortcut opens no menu, so its item
/// is on wherever the view has the keyboard (`WorkspaceWindowModel.takesEditorCommands`), and the view beeps where it
/// can't act, as for a key it has no use for.
@MainActor
@Observable
final class MenuTracking: NSObject {
    private(set) var isTracking = false

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(trackingBegan), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(trackingEnded), name: NSMenu.didEndTrackingNotification, object: nil)
    }

    // Posted on the main thread as a menu starts tracking, before it shows: a hop to the main actor would land after.
    @objc private func trackingBegan() {
        isTracking = true
    }

    @objc private func trackingEnded() {
        isTracking = false
    }
}
