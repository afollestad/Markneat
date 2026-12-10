import Foundation

/// What a note's share says, as a fetch delivers its record: how this account takes part, and what invitations show.
struct SyncShareInfo: Equatable, Sendable {
    enum Permission: Sendable {
        case readOnly
        case readWrite
    }

    struct Access: Equatable, Sendable {
        let isOwner: Bool
        let permission: Permission
        let canInvite: Bool
    }

    /// The share record's own ID, which the note it shares names (`SyncRecord.shareName`); its zone names the owner.
    let id: SyncRecordID
    /// This account's.
    let access: Access
    /// How many people besides the owner take part or are invited.
    let participantCount: Int
    /// Whether anyone with the link may join.
    var byLink = false
    /// What invitations call the note.
    var title: String?
    /// The owner's name as their Apple Account gives it.
    var ownerName: String?
    /// This account's name likewise, which a shared note names as its editor in place of a Mac's
    /// (`SyncPayloads.File.editedOn`).
    var userName: String?
}
