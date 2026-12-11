import AppKit
import MarkneatKit

extension LiveSystem {
    func chooseWorkspace(
        forSharedNote title: String?,
        among workspaces: [InternalWorkspace],
        suggested: WorkspaceID,
        turningOnSync: Bool,
        in window: NSWindow?
    ) async -> WorkspaceID? {
        let alert = NSAlert()
        alert.messageText = title.map { "Where should “\($0)” go?" } ?? "Where should the shared note go?"
        alert.informativeText = "Choose the iCloud workspace to keep it in."
            + (turningOnSync ? " This turns on iCloud sync for your workspaces, which brings the note here and keeps it up to date." : "")
        alert.addButton(withTitle: turningOnSync ? "Turn On Sync and Open" : "Open")
        alert.addButton(withTitle: "Cancel")
        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26), pullsDown: false)
        // Through the menu: `addItem(withTitle:)` drops an item named as one before it, as two workspaces may be.
        workspaces.forEach { popUp.menu?.addItem(withTitle: $0.name, action: nil, keyEquivalent: "") }
        popUp.selectItem(at: workspaces.firstIndex { $0.id == suggested } ?? 0)
        popUp.setAccessibilityLabel("Workspace")
        alert.accessoryView = popUp
        let response = if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        guard response == .alertFirstButtonReturn, workspaces.indices.contains(popUp.indexOfSelectedItem) else {
            return nil
        }
        return workspaces[popUp.indexOfSelectedItem].id
    }

    func showNotice(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }
}
