import Foundation

/// What `workspaces.json` holds (`InternalWorkspaceRegistry`).
struct RegistryFile: Codable, Equatable {
    var workspaces: [InternalWorkspace]
    var lastUsed: WorkspaceID?
    /// By workspace ID; a dictionary keyed by `WorkspaceID` itself would be written in no fixed order.
    private var folders: [String: UInt64]
    /// The file number of the folder that holds the list, the workspaces and what sync keeps.
    var home: UInt64?
    private var deletions: [String: Date]
    /// Whether decoding dropped an entry it couldn't read. Never stored.
    var skippedEntries = false

    init(workspaces: [InternalWorkspace], lastUsed: WorkspaceID?, folders: [WorkspaceID: UInt64], home: UInt64?, deletions: [WorkspaceID: Date]) {
        self.workspaces = workspaces
        self.lastUsed = lastUsed
        self.folders = Dictionary(uniqueKeysWithValues: folders.map { ($0.key.rawValue, $0.value) })
        self.home = home
        self.deletions = Dictionary(uniqueKeysWithValues: deletions.map { ($0.key.rawValue, $0.value) })
    }

    /// When the person last deleted each workspace here, kept for good.
    var deletionDates: [WorkspaceID: Date] {
        Dictionary(uniqueKeysWithValues: deletions.map { (WorkspaceID(rawValue: $0.key), $0.value) })
    }

    /// Each workspace's folder's file number.
    var folderNumbers: [WorkspaceID: UInt64] {
        Dictionary(uniqueKeysWithValues: folders.map { (WorkspaceID(rawValue: $0.key), $0.value) })
    }

    /// A malformed entry is dropped alone, so the others keep their IDs (which windows and view state refer to); its
    /// folder is adopted again as the workspace it records.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var entries = try container.nestedUnkeyedContainer(forKey: .workspaces)
        workspaces = []
        while !entries.isAtEnd {
            if let workspace = try? entries.decode(InternalWorkspace.self) {
                workspaces.append(workspace)
            } else {
                _ = try entries.decode(Skipped.self)
                skippedEntries = true
            }
        }
        lastUsed = try? container.decodeIfPresent(WorkspaceID.self, forKey: .lastUsed)
        folders = (try? container.decode([String: UInt64].self, forKey: .folders)) ?? [:]
        home = try? container.decodeIfPresent(UInt64.self, forKey: .home)
        deletions = (try? container.decode([String: Date].self, forKey: .deletions)) ?? [:]
    }

    static func == (lhs: RegistryFile, rhs: RegistryFile) -> Bool {
        lhs.workspaces == rhs.workspaces && lhs.lastUsed == rhs.lastUsed && lhs.folders == rhs.folders && lhs.home == rhs.home
            && lhs.deletions == rhs.deletions
    }

    private enum CodingKeys: String, CodingKey {
        case workspaces
        case lastUsed
        case folders
        case home
        case deletions
    }

    /// Decodes anything, to step past an entry that isn't a workspace.
    private struct Skipped: Decodable {
        init(from decoder: any Decoder) {}
    }
}
