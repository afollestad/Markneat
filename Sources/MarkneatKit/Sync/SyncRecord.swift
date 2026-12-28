import Foundation

/// A record zone: one per iCloud workspace, holding its name, folders, and files, so deleting a workspace deletes all it
/// held at once; and `library` for what workspaces share: settings, and the tombstones of deleted workspaces. `shared` is
/// another person's workspace zone, told apart from same-named ones by its owner. Parsing names is strict.
enum SyncZone: Hashable, Sendable {
    case library
    case workspace(WorkspaceID)
    case shared(owner: String, workspace: WorkspaceID)

    static let libraryName = "library"
    static let workspacePrefix = "workspace-"
    /// Between a shared zone's owner and its name in `storageKey`; no owner or zone name holds it.
    private static let ownerSeparator: Character = "+"

    /// The zone's name in its owner's database.
    var name: String {
        switch self {
        case .library: Self.libraryName
        case .workspace(let id), .shared(_, let id): Self.workspacePrefix + id.rawValue
        }
    }

    /// Who owns the zone, as CloudKit names them: `nil` for this account.
    var owner: String? {
        if case .shared(let owner, _) = self {
            return owner
        }
        return nil
    }

    /// What names the zone in what sync keeps, as a file name too: its name, after its owner's for a shared zone.
    var storageKey: String {
        owner.map { "\($0)\(Self.ownerSeparator)\(name)" } ?? name
    }

    /// `nil` for any name Markneat never writes, which a fetch ignores rather than acting on.
    init?(name: String) {
        if name == Self.libraryName {
            self = .library
        } else if name.hasPrefix(Self.workspacePrefix), let id = SyncZone.workspaceID(String(name.dropFirst(Self.workspacePrefix.count))) {
            self = .workspace(id)
        } else {
            return nil
        }
    }

    /// `owner`'s zone `name` as the shared database names it; `nil` for anything but a workspace's zone, so no one can
    /// share a zone that would read as this account's library.
    init?(name: String, sharedBy owner: String) {
        guard case .workspace(let id) = SyncZone(name: name), SyncZone.isValidOwner(owner) else {
            return nil
        }
        self = .shared(owner: owner, workspace: id)
    }

    /// The zone `storageKey` names, or `nil` for a key it never makes.
    init?(storageKey key: String) {
        if let separator = key.firstIndex(of: Self.ownerSeparator) {
            self.init(name: String(key[key.index(after: separator)...]), sharedBy: String(key[..<separator]))
        } else {
            self.init(name: key)
        }
    }

    /// This account's workspace the zone holds; `nil` for the library and for another person's zone.
    var workspace: WorkspaceID? {
        if case .workspace(let id) = self {
            return id
        }
        return nil
    }

    /// A workspace ID as Markneat makes them (`WorkspaceID.notes`, or a lowercase UUID), or `nil`.
    private static func workspaceID(_ text: String) -> WorkspaceID? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        guard !text.isEmpty, text.count <= 64, text.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return WorkspaceID(rawValue: text)
    }

    /// An owner as CloudKit names users (`_` and hex), loosely: nothing that could leave a file name, or split its key
    /// or a zone file's name (`SyncBaseStore`).
    private static func isValidOwner(_ text: String) -> Bool {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return !text.isEmpty && text.count <= 255 && text.allSatisfy { allowed.contains($0) }
    }
}

/// What a record holds. Each kind lives in one kind of zone, so a record of the wrong kind there is ignored. The raw
/// values are CloudKit's record type names, permanent once deployed to Production: never rename one.
enum SyncRecordType: String, Hashable, Sendable, CaseIterable {
    case settings = "Settings"
    case tombstone = "WorkspaceTombstone"
    case workspace = "Workspace"
    case folder = "Folder"
    case file = "File"
    case placement = "Placement"
    case pin = "Pin"
    case notesLock = "NotesLock"
}

struct SyncRecordID: Hashable, Sendable, CustomStringConvertible, Comparable {
    let zone: SyncZone
    let name: String

    var description: String {
        "\(zone.storageKey)/\(name)"
    }

    static func < (lhs: SyncRecordID, rhs: SyncRecordID) -> Bool {
        lhs.description < rhs.description
    }

    /// Whether `name` is safe as a file's name, as all of Markneat's and CloudKit's share names are: anyone who can edit a
    /// shared note can save a record there under any name.
    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.utf8.count <= 255 && name.utf8.allSatisfy(nameBytes.contains)
    }

    private static let nameBytes = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.".utf8)

    static let settings = SyncRecordID(zone: .library, name: "settings")
    static let notesLock = SyncRecordID(zone: .library, name: "notes-lock")
    static let workspaceName = "workspace"
    /// `Welcome.md` in Notes: every Mac makes one on its first launch, and a fixed name lets them meet as one file.
    static let welcomeName = "welcome"
    /// Notes' `Welcome.md`, the one item every Mac names alike (`WorkspaceSync.newID`).
    static let notesWelcome = SyncRecordID(zone: .workspace(.notes), name: welcomeName)
    static let folderPrefix = "folder-"
    static let filePrefix = "file-"
    static let tombstonePrefix = "tombstone-"
    static let placementPrefix = "placement-"
    static let pinPrefix = "pin-"

    static func workspace(_ id: WorkspaceID) -> SyncRecordID {
        SyncRecordID(zone: .workspace(id), name: workspaceName)
    }

    static func tombstone(_ id: WorkspaceID) -> SyncRecordID {
        SyncRecordID(zone: .library, name: tombstonePrefix + id.rawValue)
    }

    /// The workspace a tombstone record names, or `nil` for any other record.
    var tombstonedWorkspace: WorkspaceID? {
        guard zone == .library, name.hasPrefix(Self.tombstonePrefix) else {
            return nil
        }
        return SyncZone(name: SyncZone.workspacePrefix + name.dropFirst(Self.tombstonePrefix.count))?.workspace
    }

    /// Where `root`, a note another person shares, sits in this account's workspaces: named after the note, so each of the
    /// account's Macs that places it names the same record (`SyncPayloads.Placement`).
    static func placement(of root: SyncRecordID) -> SyncRecordID {
        let digest = SyncDigest.of(Data("\(root.zone.storageKey)/\(root.name)".utf8))
        return SyncRecordID(zone: .library, name: placementPrefix + digest.prefix(32))
    }

    var isPlacement: Bool {
        zone == .library && name.hasPrefix(Self.placementPrefix)
    }

    /// That `file`, a note, is pinned: named after the note, as `placement(of:)` is, so each Mac that pins it names the
    /// same record (`SyncPayloads.Pin`).
    static func pin(of file: SyncRecordID) -> SyncRecordID {
        let digest = SyncDigest.of(Data("\(file.zone.storageKey)/\(file.name)".utf8))
        return SyncRecordID(zone: .library, name: pinPrefix + digest.prefix(32))
    }

    var isPin: Bool {
        zone == .library && name.hasPrefix(Self.pinPrefix)
    }

    /// A new identity for a folder or file found in a workspace.
    static func make(_ type: SyncRecordType, in zone: SyncZone) -> SyncRecordID {
        let prefix = type == .folder ? folderPrefix : filePrefix
        return SyncRecordID(zone: zone, name: prefix + UUID().uuidString.lowercased())
    }
}

/// A file's bytes as a record carries them: inline when small, otherwise a file sync owns, which applying moves into
/// place and sending reads (`CloudKitRecords` sends it as an asset).
enum SyncContent: Equatable, Sendable {
    case inline(Data)
    case file(URL)

    /// The bytes, read from the file when there is one; `nil` when it can't be read.
    func data() -> Data? {
        switch self {
        case .inline(let data): data
        case .file(let url): try? Data(contentsOf: url, options: .mappedIfSafe)
        }
    }
}

/// The account that saved a record's version.
enum SyncEditor: Codable, Hashable, Sendable {
    case thisAccount
    /// Another, by its user record's name, as a share's people carry it (`SharePerson.userID`) and as a shared zone names
    /// its owner (`SyncZone.owner`).
    case account(String)
}

/// One record as sync reads and writes it, before the transport maps it onto a `CKRecord`.
struct SyncRecord: Equatable, Sendable {
    let id: SyncRecordID
    var type: SyncRecordType
    /// The item's own fields, as JSON (`SyncPayloads`); empty in a save that keeps the server's.
    var payload: Data
    /// A file's bytes; `nil` for every other type.
    var content: SyncContent?
    var schemaVersion: Int
    /// When the edit that produced this version was made, which decides a workspace's name both Macs changed.
    var editedAt: Date
    /// The server's version of the record, opaque (`CKRecord.encodeSystemFields`); `nil` for one never saved.
    var systemFields: Data?
    /// When the server last saved it, which caps `editedAt`, so a Mac whose clock runs ahead can't win every rename.
    var serverModifiedAt: Date?
    /// The server's tag for this version (`CKRecord.recordChangeTag`), the same however the record reached this Mac.
    var changeTag: String?
    /// When the server first saved the record, the same for each of its versions: one made again, as a workspace's
    /// record in a zone deleted and made again under its name, has a later one.
    var serverCreatedAt: Date?
    /// The record name of the note whose share holds this one, a file it embeds (`CKRecord.parent`), in the same zone.
    var parent: String?
    /// The record name of a shared note's share (`CKRecord.share`), which only saving the share sets.
    var shareName: String?
    /// Who saved this version, as the server says (`CKRecord.lastModifiedUserRecordID`).
    var modifiedBy: SyncEditor?
    /// Who saved the first one (`CKRecord.creatorUserRecordID`): this account's devices save others' files again, as to move one.
    var createdBy: SyncEditor?
    /// Whether this version doesn't know its type, for which `type` only stands in.
    var isUnknownType = false

    init(
        id: SyncRecordID,
        type: SyncRecordType,
        payload: Data,
        content: SyncContent? = nil,
        schemaVersion: Int = SyncPayloads.schemaVersion,
        editedAt: Date = .distantPast,
        systemFields: Data? = nil,
        serverModifiedAt: Date? = nil,
        changeTag: String? = nil,
        serverCreatedAt: Date? = nil,
        parent: String? = nil,
        shareName: String? = nil,
        modifiedBy: SyncEditor? = nil
    ) {
        self.id = id
        self.type = type
        self.payload = payload
        self.content = content
        self.schemaVersion = schemaVersion
        self.editedAt = editedAt
        self.systemFields = systemFields
        self.serverModifiedAt = serverModifiedAt
        self.changeTag = changeTag
        self.serverCreatedAt = serverCreatedAt
        self.parent = parent
        self.shareName = shareName
        self.modifiedBy = modifiedBy
    }

    /// When the edit happened, as far as a merge may trust it.
    var trustedEditedAt: Date {
        serverModifiedAt.map { min(editedAt, $0) } ?? editedAt
    }

    /// Whether this account saved it, or the server doesn't say who did.
    var isOwn: Bool {
        (modifiedBy ?? .thisAccount) == .thisAccount
    }

    /// Whether someone else made the file or saved it last.
    var isOthersFile: Bool {
        !isOwn || (createdBy ?? .thisAccount) != .thisAccount
    }

    /// Whether the record counts in `zone`: anyone who can edit a shared note can save one of any type under it, so a
    /// workspace's name and folders count only as this account saved them, or the server doesn't say who did.
    func belongs(in zone: SyncZone) -> Bool {
        switch (type, zone) {
        case (.settings, .library), (.tombstone, .library), (.placement, .library), (.pin, .library), (.notesLock, .library): true
        case (.workspace, .workspace), (.folder, .workspace): isOwn
        case (.file, .workspace): !isUnknownType || isOwn
        // A note and the media it embeds are all a share holds.
        case (.file, .shared): true
        default: false
        }
    }
}
