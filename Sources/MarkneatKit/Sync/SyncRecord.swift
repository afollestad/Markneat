import Foundation

/// A record zone: one per iCloud workspace, holding its name, folders, and files, so deleting a workspace deletes all it
/// held at once; and `library` for what workspaces share: settings, and the tombstones of deleted workspaces. Names are
/// the only zone identity CloudKit sees, so parsing them is strict.
enum SyncZone: Hashable, Sendable {
    case library
    case workspace(WorkspaceID)

    static let libraryName = "library"
    static let workspacePrefix = "workspace-"

    var name: String {
        switch self {
        case .library: Self.libraryName
        case .workspace(let id): Self.workspacePrefix + id.rawValue
        }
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
}

/// What a record holds. Each kind lives in one kind of zone, so a record of the wrong kind there is ignored. The raw
/// values are CloudKit's record type names, permanent once deployed to Production: never rename one.
enum SyncRecordType: String, Hashable, Sendable, CaseIterable {
    case settings = "Settings"
    case tombstone = "WorkspaceTombstone"
    case workspace = "Workspace"
    case folder = "Folder"
    case file = "File"

    func belongs(in zone: SyncZone) -> Bool {
        switch (self, zone) {
        case (.settings, .library), (.tombstone, .library): true
        case (.workspace, .workspace), (.folder, .workspace), (.file, .workspace): true
        default: false
        }
    }
}

struct SyncRecordID: Hashable, Sendable, CustomStringConvertible, Comparable {
    let zone: SyncZone
    let name: String

    var description: String {
        "\(zone.name)/\(name)"
    }

    static func < (lhs: SyncRecordID, rhs: SyncRecordID) -> Bool {
        lhs.description < rhs.description
    }

    static let settings = SyncRecordID(zone: .library, name: "settings")
    static let workspaceName = "workspace"
    /// `Welcome.md` in Notes: every Mac makes one on its first launch, and a fixed name lets them meet as one file.
    static let welcomeName = "welcome"
    /// Notes' `Welcome.md`, the one item every Mac names alike (`WorkspaceSync.newID`).
    static let notesWelcome = SyncRecordID(zone: .workspace(.notes), name: welcomeName)
    static let folderPrefix = "folder-"
    static let filePrefix = "file-"
    static let tombstonePrefix = "tombstone-"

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

/// One record as sync reads and writes it, before the transport maps it onto a `CKRecord`.
struct SyncRecord: Equatable, Sendable {
    let id: SyncRecordID
    var type: SyncRecordType
    /// The item's own fields, as JSON (`SyncPayloads`).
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
        serverCreatedAt: Date? = nil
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
    }

    /// When the edit happened, as far as a merge may trust it.
    var trustedEditedAt: Date {
        serverModifiedAt.map { min(editedAt, $0) } ?? editedAt
    }
}
