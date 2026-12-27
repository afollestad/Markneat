import Foundation

/// Where iCloud sync stands, for Settings and the sidebar.
public enum SyncStatus: Equatable, Sendable {
    /// This build has no iCloud entitlement (ad hoc builds, tests).
    case unavailable
    case off
    case signedOut
    case syncing
    case upToDate(Date)
    /// Paused: a different iCloud account is signed in than this Mac's workspaces last synced with.
    case accountChanged
    /// Turned off because Markneat's iCloud data was deleted or reset; turning sync on again uploads this Mac's copy.
    case stopped(SyncStopReason)
    case failed(String)
}

public enum SyncStopReason: Equatable, Sendable {
    /// Deleted in System Settings.
    case dataDeleted
    /// The account's end-to-end encrypted data was reset.
    case encryptionReset
}

/// What to do with this Mac's workspaces once a different iCloud account signs in.
public enum AccountChoice: Equatable, Sendable {
    /// Sync them into the new account, merged with what it holds.
    case merge
    /// Move them to the Trash, after the backup every first sync takes, and take the new account's.
    case startFresh
}

/// What sync needs of the app around it: whether a file has edits not on disk yet, and windows that let go of a
/// workspace or follow its folder.
@MainActor
public protocol WorkspaceSyncHost: AnyObject {
    /// Whether the file at `url` is open with edits not on disk yet; another Mac's change to it waits until they're saved.
    func hasUnsavedEdits(at url: URL) -> Bool
    /// Lets go of every file in the workspace before sync moves its folder to the Trash; `false` when one holds edits that
    /// couldn't be saved, which keeps the workspace.
    func releaseWorkspace(_ id: WorkspaceID) async -> Bool
    /// The workspace is gone: windows that showed it show another.
    func workspaceRemoved(_ id: WorkspaceID)
    /// The workspace's folder moved for a name another Mac gave it: windows that show it follow.
    func workspaceRenamed(_ id: WorkspaceID)
    /// The workspace's pinned notes, by path (`WorkspaceSync.setPinnedPaths`); `nil` while they can't be read.
    func pinnedPaths(in id: WorkspaceID) -> Set<String>?
    /// Sync changed the workspace's pinned notes.
    func pinnedPathsChanged(_ paths: Set<String>, in id: WorkspaceID)
    /// What sync's monitor heard change under the workspaces' folder, where a workspace no window shows has no other.
    func filesChanged(_ events: [WorkspaceFileEvent])
}
