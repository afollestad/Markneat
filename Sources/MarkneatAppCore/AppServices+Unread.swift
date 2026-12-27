import MarkneatKit

/// What the stores couldn't read at launch, as when a push launches the app before the device's first unlock.
extension AppServices {
    /// Tries again; whether everything reads.
    @discardableResult
    package func readAgain() -> Bool {
        workspaces.readAgain()
        workspaceState.readAgain()
        restoreSet.readAgain()
        recents.readAgain()
        notesLock.readAgain()
        settings.readAgain()
        iCloud.settingsRead()
        return !workspaces.isUnread && !workspaceState.isUnread
    }
}
