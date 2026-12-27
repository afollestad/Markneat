import CloudKit
import Foundation

@testable import MarkneatKit

/// Notes shared as CloudKit shares a record hierarchy: a share names its root note (`SyncRecord.shareName`), and a
/// record belongs to the share its `parent` chain reaches. Every operation here is one a person does in the sharing UI,
/// or the owner's Markneat does through the share service, so it changes the server directly. Each moves the timeline on,
/// as saving the share's record does, so a round of sync that changed one isn't taken as settled.
extension SyncTestCloud {
    typealias Permission = SyncShareInfo.Permission

    enum Role {
        case privateUser
        /// Invited by name, and may invite others.
        case administrator
        /// Joined through the link, so the link's permission is theirs.
        case publicUser
    }

    enum ParticipantState {
        case pending
        case accepted
        case left
    }

    struct Participant {
        var permission: Permission
        var role: Role
        var state: ParticipantState
    }

    struct Share {
        let name: String
        let root: SyncRecordID
        /// What anyone with the link may do; `nil` when the link is off.
        var publicPermission: Permission?
        /// By account.
        var participants: [String: Participant] = [:]
    }

    /// The file at `path` in `workspace`.
    func fileID(_ path: String, in workspace: WorkspaceID = .notes) -> SyncRecordID? {
        records.first { id, record in
            id.zone == .workspace(workspace) && record.type == .file
                && SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.path == path
        }?.key
    }

    /// The share's record ID in this database.
    func shareID(_ name: String) -> SyncRecordID? {
        shares[name].map { SyncRecordID(zone: $0.root.zone, name: name) }
    }

    /// Shares `root` as the share service does, saving the share with the root, whose new version names it, written at
    /// the shared schema version and naming `editor` (`ShareableNote.editor`), not a Mac; `nil` when it's gone or already
    /// shared.
    func share(_ root: SyncRecordID, editor: String? = nil, as newShare: String? = nil) -> String? {
        guard let record = records[root], record.shareName == nil else {
            return nil
        }
        let name = newShare ?? "share-" + UUID().uuidString.lowercased()
        shares[name] = Share(name: name, root: root)
        issuedShares.insert(SyncRecordID(zone: root.zone, name: name))
        restamp(root) { record in
            record.shareName = name
            record.modifiedBy = .account(ownerName)
            record.schemaVersion = SyncPayloads.sharedSchemaVersion
            if var file = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload) {
                file.editedOn = editor
                record.payload = SyncPayloads.encode(file)
            }
        }
        shareLog.append((sequence, SyncRecordID(zone: root.zone, name: name)))
        return name
    }

    /// Invites `account` to `share`; they take part once they accept.
    func invite(_ account: String, to share: String, permission: Permission = .readWrite) {
        change(share) { $0.participants[account] = Participant(permission: permission, role: .privateUser, state: .pending) }
    }

    /// `account` opens the invitation; `false` when there's none.
    @discardableResult
    func accept(_ share: String, by account: String) -> Bool {
        guard shares[share]?.participants[account]?.state == .pending else {
            return false
        }
        change(share) { $0.participants[account]?.state = .accepted }
        return true
    }

    /// `account` opens the share's link, keeping the part it was invited to if it was; `false` when the link is off.
    @discardableResult
    func acceptByLink(_ share: String, by account: String) -> Bool {
        guard let permission = shares[share]?.publicPermission else {
            return false
        }
        change(share) { share in
            if let role = share.participants[account]?.role, role != .publicUser {
                share.participants[account]?.state = .accepted
            } else {
                share.participants[account] = Participant(permission: permission, role: .publicUser, state: .accepted)
            }
        }
        return true
    }

    func setPermission(_ permission: Permission, of account: String, in share: String) {
        change(share) { $0.participants[account]?.permission = permission }
    }

    /// Lets `account` invite others to `share`, or stops it.
    func letInvite(_ invites: Bool, by account: String, in share: String) {
        change(share) { share in
            if share.participants[account]?.role != .publicUser {
                share.participants[account]?.role = invites ? .administrator : .privateUser
            }
        }
    }

    /// Turns the link on with `permission`, or off, which removes everyone who joined through it.
    func setLink(_ permission: Permission?, of share: String) {
        change(share) { share in
            share.publicPermission = permission
            if permission == nil {
                share.participants = share.participants.filter { $0.value.role != .publicUser }
            }
        }
    }

    func remove(_ account: String, from share: String) {
        change(share) { $0.participants[account] = nil }
    }

    func leave(_ share: String, by account: String) {
        change(share) { $0.participants[account]?.state = .left }
    }

    /// Stops sharing: the share is deleted, and the root's new version names none.
    func stopSharing(_ share: String) {
        guard let root = shares.removeValue(forKey: share)?.root else {
            return
        }
        restamp(root) { $0.shareName = nil }
        shareLog.append((sequence, SyncRecordID(zone: root.zone, name: share)))
    }

    /// Sets the share parent of the file at `id`, or clears it, as the owner's sync does.
    func setParent(of id: SyncRecordID, to parent: SyncRecordID?) {
        restamp(id) { $0.parent = parent?.name }
    }

    /// The live share `id` belongs to: its own as a root, otherwise the one its parent chain reaches.
    func shareHolding(_ id: SyncRecordID) -> Share? {
        var current = id
        var visited: Set<SyncRecordID> = []
        while let record = records[current], visited.insert(current).inserted {
            if let name = record.shareName {
                return shares[name]
            }
            guard let parent = record.parent else {
                return nil
            }
            current = SyncRecordID(zone: id.zone, name: parent)
        }
        return nil
    }

    /// What `account` may do with `share`'s records: `nil` until it accepts, and once it leaves or is removed.
    func permission(of account: String, in share: Share) -> Permission? {
        guard let participant = share.participants[account], participant.state == .accepted else {
            return nil
        }
        return participant.role == .publicUser ? share.publicPermission : participant.permission
    }

    /// The records `account` reaches in its shared database, by their ID here.
    func records(sharedWith account: String) -> [SyncRecordID: SyncRecord] {
        records.filter { id, _ in
            shareHolding(id).flatMap { permission(of: account, in: $0) } != nil
        }
    }

    /// The accounts any share of this database reaches.
    var participants: Set<String> {
        Set(shares.values.flatMap { $0.participants.filter { $0.value.state == .accepted }.keys })
    }

    private func change(_ share: String, _ change: (inout Share) -> Void) {
        guard var changed = shares[share] else {
            return
        }
        change(&changed)
        shares[share] = changed
        shareLog.append((nextSequence(), SyncRecordID(zone: changed.root.zone, name: share)))
    }

    /// The share as its owner's fetch reads it.
    func shareInfo(_ name: String) -> SyncShareInfo? {
        guard let share = shares[name], let id = shareID(name) else {
            return nil
        }
        return SyncShareInfo(
            id: id,
            access: .init(isOwner: true, permission: .readWrite, canInvite: true),
            participantCount: share.participants.values.filter { $0.state != .left }.count,
            byLink: share.publicPermission != nil,
            linkCanEdit: share.publicPermission == .readWrite,
            ownerName: namesItself ? userName : nil,
            userName: namesItself ? userName : nil,
            people: people(of: share, readBy: account, namedToItself: namesItself)
        )
    }

    /// Who `share` names as `reader` reads it, through `CloudKitRecords.people`: an invitation by its address until
    /// it's accepted.
    func people(of share: Share, readBy reader: String?, namedToItself: Bool = true) -> [SharePerson] {
        let name = { (account: String) in
            (account == reader ? !namedToItself : self.unnamedAccounts.contains(account)) ? nil : Self.userName(of: account)
        }
        // CloudKit names this account's own user record `CKCurrentUserDefaultName`.
        let userID = { (account: String) in account == reader ? nil : Self.userRecordName(of: account) }
        let owner = CloudKitRecords.ShareParticipant(id: account ?? "", role: .owner, name: account.flatMap(name), userID: account.flatMap(userID))
        let others = share.participants.filter { $0.value.state != .left }.map { account, participant in
            let permission = participant.role == .publicUser ? share.publicPermission : participant.permission
            return CloudKitRecords.ShareParticipant(
                id: account,
                role: participant.role == .administrator ? .administrator : participant.role == .publicUser ? .publicUser : .privateUser,
                permission: permission == .readWrite ? .readWrite : .readOnly,
                status: participant.state == .accepted ? .accepted : .pending,
                name: participant.state == .accepted ? name(account) : nil,
                contact: participant.role == .publicUser ? nil : "\(account)@example.com",
                userID: participant.state == .accepted ? userID(account) : nil
            )
        }
        let everyone = [owner] + others
        return CloudKitRecords.people(everyone, current: everyone.first { $0.id == reader })
    }
}
