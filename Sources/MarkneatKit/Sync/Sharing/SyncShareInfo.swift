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
    /// Whether those who join through the link may edit.
    var linkCanEdit = false
    /// What invitations call the note.
    var title: String?
    /// The owner's name as their Apple Account gives it.
    var ownerName: String?
    /// This account's name likewise, which a shared note names as its editor (`WorkspaceSync.sharingName`).
    var userName: String?
    /// The owner, then those `participantCount` counts.
    var people: [SharePerson] = []
}

/// Someone a note's share names: its owner, or a person invited to it or who joined.
public struct SharePerson: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable {
        case owner
        /// Invited by name, and may invite others.
        case administrator
        case participant
    }

    /// As their Apple Account gives it, or else as their edits did (`named(by:)`); `nil` when neither does, as for many
    /// invitations not yet accepted.
    public internal(set) var name: String?
    /// The email address or phone number they were invited at: only on the owner's Macs, since only the owner chose it.
    public internal(set) var contact: String?
    public internal(set) var role: Role
    public internal(set) var canEdit: Bool
    public internal(set) var hasAccepted: Bool
    /// Whether it's this account.
    public internal(set) var isCurrentUser: Bool
    /// Their user record's name (`SyncEditor.account`).
    var userID: String?

    init(
        name: String?, contact: String? = nil, role: Role, canEdit: Bool, hasAccepted: Bool, isCurrentUser: Bool = false, userID: String? = nil
    ) {
        self.name = name
        self.contact = contact
        self.role = role
        self.canEdit = canEdit
        self.hasAccepted = hasAccepted
        self.isCurrentUser = isCurrentUser
        self.userID = userID
    }

    /// Named as their versions last were where the share gives no name, as for a Managed Apple Account
    /// (`WorkspaceSync.sharingName`).
    func named(by names: [String: String]) -> SharePerson {
        var person = self
        person.name = name ?? userID.flatMap { names[$0] }
        return person
    }

    /// `people` in a lasting order, so a share whose participants CloudKit lists anew reads as unchanged: the owner, then
    /// those who joined, then invitations, each by name.
    static func listed(_ people: [SharePerson]) -> [SharePerson] {
        people.sorted { first, second in
            let rank = { (person: SharePerson) in person.role == .owner ? 0 : person.hasAccepted ? 1 : 2 }
            if rank(first) != rank(second) {
                return rank(first) < rank(second)
            }
            let key = { (person: SharePerson) in person.name ?? person.contact ?? "" }
            let order = key(first).localizedStandardCompare(key(second))
            if order != .orderedSame {
                return order == .orderedAscending
            }
            // People CloudKit gives no name to alike still differ in what they may do.
            let rest = { (person: SharePerson) in
                [key(person), person.contact ?? "", person.role.rawValue, "\(person.canEdit)", "\(person.isCurrentUser)", person.userID ?? ""]
            }
            return rest(first).lexicographicallyPrecedes(rest(second))
        }
    }
}
