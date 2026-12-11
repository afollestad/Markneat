import Foundation

extension SyncBaseStore {
    /// One of a shared note's latest edits (`Records.edits`), kept as its version said, so who it was is worked out when
    /// shown, from the share as it is then (`ShareEdit.listed`).
    struct Edit: Codable, Equatable {
        /// Who saved it, as the server said; `nil` when it didn't.
        var editor: SyncEditor?
        /// The name its version carried (`SyncPayloads.File.editedOn`), for when `editor` names no one the share does, or
        /// names someone it gives no name (`Records.names`); `nil` when the Mac that saved it had none.
        var editedOn: String?
        /// By this Mac's clock.
        var date: Date

        static let kept = 5

        /// `record`'s version, made `skew` behind this Mac's clock; `editor` stands for the server's word where this Mac knows
        /// better.
        init(_ record: SyncRecord, skew: TimeInterval, editor: SyncEditor? = nil) {
            self.editor = editor ?? record.modifiedBy
            // Below the shared version, it's a Mac's name.
            if record.schemaVersion >= SyncPayloads.sharedSchemaVersion {
                editedOn = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.editedOn
            }
            date = record.trustedEditedAt.addingTimeInterval(skew)
        }

        init(editor: SyncEditor?, editedOn: String? = nil, date: Date) {
            self.editor = editor
            self.editedOn = editedOn
            self.date = date
        }

        /// `edits` by time, each run of one person's as its last, and only the latest `kept`.
        static func latest(_ edits: [Edit]) -> [Edit] {
            var runs: [Edit] = []
            for edit in edits.sorted(by: { $0.date < $1.date }) {
                if let last = runs.last, last.isBySame(as: edit) {
                    runs[runs.count - 1] = edit
                } else {
                    runs.append(edit)
                }
            }
            return Array(runs.suffix(kept))
        }

        private func isBySame(as other: Edit) -> Bool {
            editor != nil || other.editor != nil ? editor == other.editor : editedOn == other.editedOn
        }
    }
}

/// One of a shared note's latest edits, as who made it reads on this Mac.
public struct ShareEdit: Hashable, Sendable {
    /// `nil` when neither the share nor their version gives one.
    public let name: String?
    public let isCurrentUser: Bool
    /// Whether the share's owner made it, when someone else is: this account's own read as `isCurrentUser`.
    public let isOwner: Bool
    /// By this Mac's clock.
    public let date: Date

    init(name: String?, isCurrentUser: Bool, isOwner: Bool = false, date: Date) {
        self.name = name
        self.isCurrentUser = isCurrentUser
        self.isOwner = isOwner
        self.date = date
    }

    /// Whose a shared note is, for its edits that name no one else.
    enum Owner {
        case thisAccount
        /// Another account, by the name its share gives, or else its versions last did (`Records.names`), and the user
        /// record name its zone does (`SyncZone.owner`).
        case other(name: String?, id: String?)
    }

    /// `edits`, newest first, each run of one person's as its latest. `people` are the share's (`SharePerson.userID`), and
    /// `userName` this account's (`SyncBaseStore.State.userName`).
    static func listed(_ edits: [SyncBaseStore.Edit], people: [SharePerson], owner: Owner, userName: String?) -> [ShareEdit] {
        // Each with who made it, which tells apart people with one name, or none.
        let resolved = edits.reversed().map { edit -> (edit: ShareEdit, who: String) in
            let ownersEdit: (edit: ShareEdit, who: String) = switch owner {
            case .thisAccount: (ShareEdit(name: userName, isCurrentUser: true, isOwner: true, date: edit.date), "you")
            case .other(let name, _): (ShareEdit(name: name ?? edit.editedOn, isCurrentUser: false, isOwner: true, date: edit.date), "owner")
            }
            switch edit.editor {
            case .thisAccount:
                return (ShareEdit(name: userName, isCurrentUser: true, date: edit.date), "you")
            case .account(let id):
                if let person = people.first(where: { $0.userID == id }) {
                    let isOwner = person.role == .owner
                    let name = person.name ?? (isOwner ? ownersEdit.edit.name : edit.editedOn)
                    let listed = ShareEdit(name: name, isCurrentUser: person.isCurrentUser, isOwner: isOwner, date: edit.date)
                    return (listed, person.isCurrentUser ? "you" : "user:" + id)
                }
                if case .other(_, let ownerID) = owner, ownerID == id {
                    return ownersEdit
                }
                return (ShareEdit(name: edit.editedOn, isCurrentUser: false, date: edit.date), "user:" + id)
            case nil:
                guard let name = edit.editedOn else {
                    return ownersEdit
                }
                let isThisAccount = name == userName
                return (ShareEdit(name: name, isCurrentUser: isThisAccount, date: edit.date), isThisAccount ? "you" : "name:" + name)
            }
        }
        // This account's own edits read as one run however the server named their saver.
        var listed: [ShareEdit] = []
        var last: String?
        for (edit, who) in resolved where who != last {
            listed.append(edit)
            last = who
        }
        return listed
    }
}
