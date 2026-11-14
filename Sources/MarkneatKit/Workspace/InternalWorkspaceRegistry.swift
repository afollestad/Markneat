import Foundation
import Observation

/// The iCloud workspaces on this Mac, stored as `workspaces.json` beside their folders.
///
/// There is always at least one: the first launch creates "Notes" (`WorkspaceID.notes`) with a `Welcome.md`, and
/// deleting the last workspace is refused. Folders found under `Workspaces/` that the list doesn't know, as after a
/// lost `workspaces.json`, are adopted rather than hidden.
@MainActor
@Observable
public final class InternalWorkspaceRegistry {
    public static let defaultName = "Notes"

    /// Sorted by name.
    public internal(set) var workspaces: [InternalWorkspace] = []
    /// The workspace launch and the Dock icon open; always one of `workspaces`.
    public private(set) var lastUsedID: WorkspaceID = .notes
    @ObservationIgnored let directory: URL
    @ObservationIgnored private let file: StoredJSON<RegistryFile>
    @ObservationIgnored private let trash: any FileTrashing
    /// Told of each workspace the person creates, renames, or deletes here, for sync to send (`WorkspaceSync`); never of
    /// a change sync applies through its own entry points (`InternalWorkspaceRegistry+Sync.swift`).
    @ObservationIgnored var onLocalChange: ((WorkspaceRegistryChange) -> Void)?

    public init(profile: AppStorageProfile) {
        directory = profile.workspacesDirectory
        file = StoredJSON(url: profile.workspaceRegistryURL)
        trash = profile.trash
        let stored = file.load()
        if stored?.skippedEntries == true {
            // The rewrite below drops what this version couldn't read, perhaps a newer version's workspaces.
            UndecodableFileBackup.preserve(profile.workspaceRegistryURL)
        }
        workspaces = stored?.workspaces ?? []
        removeAbandonedImports()
        adoptUnlistedFolders()
        if workspaces.isEmpty {
            createDefaultWorkspace()
        }
        for workspace in workspaces {
            try? FileManager.default.createDirectory(at: folder(of: workspace), withIntermediateDirectories: true)
        }
        workspaces.sort(by: Self.isOrderedBefore)
        lastUsedID = stored?.lastUsed.flatMap { id in workspaces.contains { $0.id == id } ? id : nil } ?? workspaces[0].id
        if stored != RegistryFile(workspaces: workspaces, lastUsed: lastUsedID) || stored?.skippedEntries == true {
            persist()
        }
    }

    public var lastUsed: InternalWorkspace {
        workspace(lastUsedID) ?? workspaces[0]
    }

    public func workspace(_ id: WorkspaceID) -> InternalWorkspace? {
        workspaces.first { $0.id == id }
    }

    /// The workspace's folder, or `nil` for an ID this Mac doesn't have.
    public func directory(for id: WorkspaceID) -> URL? {
        workspace(id).map(folder(of:))
    }

    @discardableResult
    public func create(named name: String) throws -> InternalWorkspace {
        let name = try validated(name, renaming: nil)
        let folderName = uniqueFolderName(for: name, excluding: nil)
        let workspace = InternalWorkspace(id: .make(), name: name, folderName: folderName)
        try FileManager.default.createDirectory(at: folder(of: workspace), withIntermediateDirectories: true)
        workspaces.append(workspace)
        workspaces.sort(by: Self.isOrderedBefore)
        persist()
        onLocalChange?(.created(workspace.id))
        return workspace
    }

    /// Where an import copies to before it becomes a workspace (`create(named:adopting:)`), not made yet: hidden among
    /// the workspaces' folders, so it's never adopted as one of them, and on their volume, so becoming one is a rename.
    /// One a quit or crash left behind is removed at the next launch.
    public func newImportFolder() -> URL {
        directory.appendingPathComponent(Self.importPrefix + UUID().uuidString, isDirectory: true)
    }

    /// Creates a workspace from `imported`, a folder copied to `newImportFolder()`: named `name`, or `name 2` and so on when
    /// another workspace has that name.
    @discardableResult
    public func create(named name: String, adopting imported: URL) throws -> InternalWorkspace {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = trimmed.isEmpty ? "Workspace" : trimmed
        var candidate = stem
        var counter = 2
        while workspaces.contains(where: { $0.name.compare(candidate, options: .caseInsensitive) == .orderedSame }) {
            candidate = "\(stem) \(counter)"
            counter += 1
        }
        let folderName = uniqueFolderName(for: candidate, excluding: nil)
        let workspace = InternalWorkspace(id: .make(), name: candidate, folderName: folderName)
        try FileManager.default.moveItem(at: imported, to: folder(of: workspace))
        workspaces.append(workspace)
        workspaces.sort(by: Self.isOrderedBefore)
        persist()
        onLocalChange?(.created(workspace.id))
        return workspace
    }

    /// Renames the workspace and its folder. The folder moves through a coordinated move, so sessions of files inside it
    /// follow them.
    public func rename(_ id: WorkspaceID, to name: String) throws {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else {
            throw WorkspaceRegistryError.notFound
        }
        let name = try validated(name, renaming: id)
        guard workspaces[index].name != name else {
            return
        }
        try setName(name, at: index)
        onLocalChange?(.renamed(id))
    }

    /// Renames the workspace at `index` and moves its folder to follow.
    func setName(_ name: String, at index: Int) throws {
        var workspace = workspaces[index]
        let current = folder(of: workspace)
        let folderName = uniqueFolderName(for: name, excluding: current)
        if folderName != workspace.folderName {
            try CoordinatedFiles.move(current, to: directory.appendingPathComponent(folderName, isDirectory: true))
            workspace.folderName = folderName
        }
        workspace.name = name
        workspaces[index] = workspace
        workspaces.sort(by: Self.isOrderedBefore)
        persist()
    }

    /// Moves the workspace's folder to the Trash and forgets the workspace. The last workspace can't be deleted.
    public func delete(_ id: WorkspaceID) throws {
        try remove(id)
        onLocalChange?(.deleted(id))
    }

    /// Moves the workspace's folder to the Trash and forgets it, telling no one.
    func remove(_ id: WorkspaceID) throws {
        guard let workspace = workspace(id) else {
            throw WorkspaceRegistryError.notFound
        }
        guard workspaces.count > 1 else {
            throw WorkspaceRegistryError.lastWorkspace
        }
        let folder = folder(of: workspace)
        if FileManager.default.fileExists(atPath: folder.path) {
            try trash.trash(folder)
        }
        workspaces.removeAll { $0.id == id }
        if lastUsedID == id {
            lastUsedID = workspaces[0].id
        }
        persist()
    }

    public func markUsed(_ id: WorkspaceID) {
        guard id != lastUsedID, workspace(id) != nil else {
            return
        }
        lastUsedID = id
        persist()
    }

    func folder(of workspace: InternalWorkspace) -> URL {
        directory.appendingPathComponent(workspace.folderName, isDirectory: true)
    }

    private func validated(_ name: String, renaming id: WorkspaceID?) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WorkspaceRegistryError.emptyName
        }
        let taken = workspaces.contains { $0.id != id && $0.name.compare(trimmed, options: .caseInsensitive) == .orderedSame }
        guard !taken else {
            throw WorkspaceRegistryError.nameTaken
        }
        return trimmed
    }

    /// `name` made safe for a folder: no `/` or `:` (Finder shows one as the other), and no leading `.`, which would
    /// hide it. Unique against the other workspaces' folders and anything else already in `Workspaces/`.
    func uniqueFolderName(for name: String, excluding current: URL?) -> String {
        var safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while safe.hasPrefix(".") {
            safe.removeFirst()
        }
        safe = safe.trimmingCharacters(in: .whitespaces)
        let stem = safe.isEmpty ? "Workspace" : safe
        var counter = 1
        while true {
            let candidate = counter == 1 ? stem : "\(stem) \(counter)"
            let registered = workspaces.contains { workspace in
                workspace.folderName.compare(candidate, options: .caseInsensitive) == .orderedSame
                    && folder(of: workspace).standardizedFileURL != current?.standardizedFileURL
            }
            let onDisk = FileNames.isTaken(directory.appendingPathComponent(candidate, isDirectory: true), excluding: current)
            if !registered, !onDisk {
                return candidate
            }
            counter += 1
        }
    }

    nonisolated static let importPrefix = ".importing-"

    /// Clears away imports a quit or crash left behind. Renaming each is quick; deleting a large one isn't, so that
    /// happens off the main actor, and a launch that ends first leaves it for the next.
    private func removeAbandonedImports() {
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var removing: [URL] = []
        for folder in contents where folder.lastPathComponent.hasPrefix(Self.importPrefix) {
            let renamed = directory.appendingPathComponent(Self.importPrefix + "removing-" + UUID().uuidString, isDirectory: true)
            if (try? FileManager.default.moveItem(at: folder, to: renamed)) != nil {
                removing.append(renamed)
            }
        }
        guard !removing.isEmpty else {
            return
        }
        Task.detached(priority: .background) {
            for folder in removing {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    private func adoptUnlistedFolders() {
        let listed = Set(workspaces.map { $0.folderName.lowercased() })
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let folders = contents
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map(\.lastPathComponent)
            .filter { !listed.contains($0.lowercased()) }
            .sorted()
        for name in folders {
            let id: WorkspaceID = name == Self.defaultName && workspace(.notes) == nil ? .notes : .make()
            workspaces.append(InternalWorkspace(id: id, name: name, folderName: name))
        }
    }

    /// Creates "Notes" with its one-time `Welcome.md`. Only a Mac with no workspace at all gets here, so deleting
    /// Welcome never brings it back.
    private func createDefaultWorkspace() {
        let notes = InternalWorkspace(id: .notes, name: Self.defaultName, folderName: Self.defaultName)
        workspaces = [notes]
        let folder = folder(of: notes)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let welcome = folder.appendingPathComponent(WelcomeTemplate.fileName)
        if !FileManager.default.fileExists(atPath: welcome.path) {
            try? Data(WelcomeTemplate.markdown.utf8).write(to: welcome, options: .withoutOverwriting)
        }
    }

    func persist() {
        // The registry is rebuilt from the folders if this write is lost, so a failure costs names, never notes.
        try? file.save(RegistryFile(workspaces: workspaces, lastUsed: lastUsedID))
    }

    static func isOrderedBefore(_ lhs: InternalWorkspace, _ rhs: InternalWorkspace) -> Bool {
        lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}

private struct RegistryFile: Codable, Equatable {
    var workspaces: [InternalWorkspace]
    var lastUsed: WorkspaceID?
    /// Whether decoding dropped an entry it couldn't read. Never stored.
    var skippedEntries = false

    init(workspaces: [InternalWorkspace], lastUsed: WorkspaceID?) {
        self.workspaces = workspaces
        self.lastUsed = lastUsed
    }

    /// A malformed entry is dropped alone, so the others keep their IDs (which windows and view state refer to); its
    /// folder is adopted again under a new one.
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
    }

    static func == (lhs: RegistryFile, rhs: RegistryFile) -> Bool {
        lhs.workspaces == rhs.workspaces && lhs.lastUsed == rhs.lastUsed
    }

    private enum CodingKeys: String, CodingKey {
        case workspaces
        case lastUsed
    }

    /// Decodes anything, to step past an entry that isn't a workspace.
    private struct Skipped: Decodable {
        init(from decoder: any Decoder) {}
    }
}
