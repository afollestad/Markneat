/// The words of `WindowSystem.chooseWorkspace`'s question.
package struct SharedNoteWorkspaceQuestion {
    package let message: String
    package let detail: String
    package let confirm: String

    package init(title: String?, turningOnSync: Bool) {
        message = title.map { "Where should “\($0)” go?" } ?? "Where should the shared note go?"
        detail = "Choose the iCloud workspace to keep it in."
            + (turningOnSync ? " This turns on iCloud sync for your workspaces, which brings the note here and keeps it up to date." : "")
        confirm = turningOnSync ? "Turn On Sync and Open" : "Open"
    }
}
