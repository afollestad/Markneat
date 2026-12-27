import Foundation

/// A synced note sharing can start from (`WorkspaceSync.shareableNote`).
public struct ShareableNote: Hashable, Sendable {
    let root: SyncRecordID
    /// Its share's record, as this Mac last agreed it.
    let share: SyncRecordID?
    /// What to name the share made should it have none, by which this Mac knows it as its own (`SyncBaseStore.madeShare`).
    let newShare: String
    /// Whom its records name as their editor once shared (`SyncShareInfo.userName`); `nil` until a share says.
    let editor: String?
    /// What the note holds here (`SyncDigest`), which the server's version must hold too before it's shared: its people
    /// would otherwise get it with links `AssetAwareMover.copyForSharing` just rewrote still leading to files it kept out.
    let digest: String
    /// The note's name, which titles its share.
    public let title: String
}

/// A share link this person opened: the note its share holds.
public struct SharedNoteLink: Hashable, Sendable {
    /// The note it shares, in its owner's zone.
    let root: SyncRecordID
    /// The note's name, as its share was last titled.
    public let title: String?
    /// Whether it's this person's own note, whose link they opened.
    public let isOwner: Bool
}

public enum CloudKitShareError: Error, Equatable, LocalizedError {
    case notANote
    case newerVersion
    case notSaved
    case notSynced

    public var errorDescription: String? {
        switch self {
        case .notANote: "This link doesn't share a Markneat note."
        case .newerVersion: "This note was last changed by a newer Markneat. Update Markneat to share it."
        case .notSaved: "iCloud didn't save the share. Try again."
        case .notSynced: "This note has changes that aren't in iCloud yet, from this device or another. Try again once it syncs."
        }
    }
}
