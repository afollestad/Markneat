import MarkneatAppCore
import SwiftUI

/// File ▸ Lock Note… and Lock Notes Now.
package struct LockMenuItems: View {
    let window: WorkspaceWindowModel?
    let notes: NotesLockService?

    package init(window: WorkspaceWindowModel?, notes: NotesLockService?) {
        self.window = window
        self.notes = notes
    }

    package var body: some View {
        LockNoteItem(window: window)
        LockNowItem(notes: notes)
    }
}

private struct LockNoteItem: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        let path = window?.lockCommandPath
        Button(window?.lockTitle(for: path) ?? MenuCommand.lockNote.title) {
            if let path, let window {
                Task { await window.changeLock(of: window.followingNaming(path)) }
            }
        }
        .disabled(path == nil)
    }
}

struct LockNowItem: View {
    let notes: NotesLockService?

    var body: some View {
        Button(MenuCommand.lockNow.title) { Task { await notes?.relock() } }
            .disabled(notes?.holdsKeys != true)
    }
}
