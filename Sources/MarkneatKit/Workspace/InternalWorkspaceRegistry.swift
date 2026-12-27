import Foundation
import Observation

/// The iCloud workspaces on this Mac, stored as `workspaces.json` beside their folders.
///
/// There is always at least one: the first launch creates "Notes" (`WorkspaceID.notes`) with a `Welcome.md`, and
/// deleting the last workspace is refused. Folders found under `Workspaces/` that the list doesn't know, as after a
/// lost `workspaces.json`, are adopted rather than hidden, as the workspaces their folders record (`WorkspaceFolderMarker`).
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
    /// Listed workspaces whose folders were gone at launch and made again, empty, as for one moved out of `Workspaces/`, or
    /// recorded nothing, as one made in Finder or put back from a backup without its attributes: sync merges each with its
    /// zone instead of taking every file it lacks for deleted (`WorkspaceSync.reconcile`). Each folder's marker says so until
    /// then, however many launches that takes, as while workspaces don't sync. A first launch's Notes is one.
    @ObservationIgnored private(set) var remadeFolders: Set<WorkspaceID> = []
    /// Listed workspaces whose folders couldn't be marked, as on a volume that keeps no extended attributes: each counts
    /// a folder recording nothing at its path as its own, so sync doesn't stop for good.
    @ObservationIgnored private var unmarkable: Set<WorkspaceID> = []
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
        followMovedFolders()
        adoptUnlistedFolders()
        if workspaces.isEmpty {
            createDefaultWorkspace()
        }
        for workspace in workspaces {
            let folder = folder(of: workspace)
            let marker = WorkspaceFolderMarker.read(from: folder)
            if marker == nil || marker?.id == workspace.id && marker?.remade == true {
                remadeFolders.insert(workspace.id)
            }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Folders that recorded nothing, ones just made again (`remade`), and names changed above record what the list says.
            mark(workspace)
        }
        workspaces.sort(by: Self.isOrderedBefore)
        lastUsedID = stored?.lastUsed.flatMap { id in workspaces.contains { $0.id == id } ? id : nil } ?? workspaces[0].id
        if stored != registryFile || stored?.skippedEntries == true {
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

    /// The workspace's folder while it's its own (`holdsItsFolder`), or `nil`, as while it's renamed in Finder or replaced
    /// by another: sync writing into it would make it again, and listing it would take every file it held for deleted, on
    /// every Mac. Sync takes it again once it's back, and the next launch follows one that moved (`followMovedFolders`).
    func intactDirectory(for id: WorkspaceID) -> URL? {
        guard let workspace = workspace(id), holdsItsFolder(workspace) else {
            return nil
        }
        return folder(of: workspace)
    }

    @discardableResult
    public func create(named name: String) throws -> InternalWorkspace {
        let name = try validated(name, renaming: nil)
        let folderName = uniqueFolderName(for: name, excluding: nil)
        let workspace = InternalWorkspace(id: .make(), name: name, folderName: folderName)
        try FileManager.default.createDirectory(at: folder(of: workspace), withIntermediateDirectories: true)
        mark(workspace)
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

    /// Creates a workspace from `imported`, a folder on the workspaces' volume the list doesn't have, as an import's copy
    /// (`newImportFolder()`) is: named `name`, or `name 2` and so on when another workspace has that name.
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
        mark(workspace)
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

    /// Renames the workspace at `index` and moves its folder to follow. Refused while its folder is moved or replaced
    /// outside Markneat (`intactDirectory`): what's at its path isn't its own, to move or mark as it.
    func setName(_ name: String, at index: Int) throws {
        var workspace = workspaces[index]
        let current = folder(of: workspace)
        guard holdsItsFolder(workspace) else {
            throw WorkspaceRegistryError.folderMoved
        }
        let folderName = uniqueFolderName(for: name, excluding: current)
        if folderName != workspace.folderName {
            try CoordinatedFiles.move(current, to: directory.appendingPathComponent(folderName, isDirectory: true))
            workspace.folderName = folderName
        }
        workspace.name = name
        workspaces[index] = workspace
        mark(workspace)
        workspaces.sort(by: Self.isOrderedBefore)
        persist()
    }

    /// Lists a deleted workspace's folder, back from Recently Deleted, as a new workspace with the name it had: its own ID
    /// went to sync as deleted.
    @discardableResult
    public func restore(_ folder: URL) throws -> InternalWorkspace {
        try create(named: WorkspaceFolderMarker.read(from: folder)?.name ?? folder.lastPathComponent, adopting: folder)
    }

    /// Moves the workspace's folder to the Trash and forgets the workspace. The last workspace can't be deleted.
    public func delete(_ id: WorkspaceID) throws {
        try remove(id)
        onLocalChange?(.deleted(id))
    }

    /// Moves the workspace's folder to the Trash, wherever in `Workspaces/` it went outside Markneat, and forgets it,
    /// telling no one. A folder at its path that isn't its own stays; one it moved to would bring it back at the next
    /// launch (`adoptUnlistedFolders`).
    func remove(_ id: WorkspaceID) throws {
        guard let workspace = workspace(id) else {
            throw WorkspaceRegistryError.notFound
        }
        guard workspaces.count > 1 else {
            throw WorkspaceRegistryError.lastWorkspace
        }
        if let folder = recordedFolder(of: workspace) {
            try trash.trash(folder)
        }
        workspaces.removeAll { $0.id == id }
        remadeFolders.remove(id)
        unmarkable.remove(id)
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

    /// Records `workspace`'s ID and name on its folder, and whether it waits to merge (`remadeFolders`), unless it already
    /// holds them. Whatever makes or moves a workspace's folder calls it: sync leaves a folder that doesn't record its
    /// workspace be (`intactDirectory`).
    func mark(_ workspace: InternalWorkspace) {
        let marker = WorkspaceFolderMarker(id: workspace.id, name: workspace.name, remade: remadeFolders.contains(workspace.id) ? true : nil)
        let folder = folder(of: workspace)
        let current = WorkspaceFolderMarker.read(from: folder)
        guard current != marker else {
            return
        }
        if marker.write(to: folder) {
            unmarkable.remove(workspace.id)
        } else if current == nil {
            // One that keeps a marker, failing once, still tells its own folder from another.
            unmarkable.insert(workspace.id)
        }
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

    /// Points each listed workspace whose folder is gone or doesn't record it at the folder that does record it,
    /// named as that folder records: after a rename whose list never saved, or folders renamed in Finder, in a chain or a
    /// swap. Otherwise another's folder would be marked as its own, and sync would take every file it had for deleted, on
    /// every Mac. One whose path holds another's folder, its own recorded nowhere, gets a new folder, which merges with
    /// its zone (`remadeFolders`); the other's is adopted as the workspace it records, unless another here has that ID.
    private func followMovedFolders() {
        var recorded: [WorkspaceID: (folderName: String, name: String)] = [:]
        for folderName in folderNames() {
            if let marker = WorkspaceFolderMarker.read(from: directory.appendingPathComponent(folderName, isDirectory: true)),
               recorded[marker.id] == nil {
                recorded[marker.id] = (folderName, marker.name)
            }
        }
        for index in workspaces.indices {
            let workspace = workspaces[index]
            guard let moved = recorded[workspace.id], !holdsItsFolder(workspace) else {
                continue
            }
            let name = moved.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? workspace.name : moved.name
            workspaces[index].folderName = moved.folderName
            workspaces[index].name = availableName(name, excluding: workspace.id)
        }
        // Its path holds another's folder, its own recorded nowhere: a new one is made, which merges (`remadeFolders`).
        for index in workspaces.indices {
            if let marker = WorkspaceFolderMarker.read(from: folder(of: workspaces[index])), marker.id != workspaces[index].id {
                workspaces[index].folderName = uniqueFolderName(for: workspaces[index].name, excluding: nil)
            }
        }
    }

    /// Whether `workspace`'s folder is there and records it, or records nothing where no marker could be written
    /// (`unmarkable`). Every other listed folder is marked from launch on (`mark`), so one recording nothing was made
    /// since, as in place of one renamed in Finder; at launch, one that records the workspace takes over from it
    /// (`followMovedFolders`), or it stays and merges (`remadeFolders`).
    private func holdsItsFolder(_ workspace: InternalWorkspace) -> Bool {
        let folder = folder(of: workspace)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        guard let marker = WorkspaceFolderMarker.read(from: folder) else {
            return unmarkable.contains(workspace.id)
        }
        return marker.id == workspace.id
    }

    /// `workspace`'s folder, or the first in `Workspaces/` that records it while that one doesn't.
    private func recordedFolder(of workspace: InternalWorkspace) -> URL? {
        if holdsItsFolder(workspace) {
            return folder(of: workspace)
        }
        return folderNames().lazy.map { self.directory.appendingPathComponent($0, isDirectory: true) }
            .first { WorkspaceFolderMarker.read(from: $0)?.id == workspace.id }
    }

    /// The folders in `Workspaces/`, by name, sorted, but hidden ones (an import's, a case-only rename's).
    private func folderNames() -> [String] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map(\.lastPathComponent)
            .sorted()
    }

    /// Adopts each folder the list doesn't have as the workspace it records, unless another here has that ID, as a Finder
    /// copy's would; otherwise under a new ID (Notes' own for a folder named "Notes", while free), named after the folder.
    /// A copy whose marker can't be rewritten stays unlisted.
    private func adoptUnlistedFolders() {
        var unmarked: [String] = []
        var copies: [String] = []
        // Recorded IDs first, so a folder recording none can't take Notes' from the one that records it.
        let listed = Set(workspaces.map { $0.folderName.lowercased() })
        for folderName in folderNames() where !listed.contains(folderName.lowercased()) {
            let marker = WorkspaceFolderMarker.read(from: directory.appendingPathComponent(folderName, isDirectory: true))
            if let marker, workspace(marker.id) == nil {
                adopt(folderName, as: marker.id, named: marker.name)
            } else if marker != nil {
                copies.append(folderName)
            } else {
                unmarked.append(folderName)
            }
        }
        for folderName in copies {
            let copy = adopt(folderName, as: .make(), named: folderName)
            // One left claiming another's ID would be given a new folder at every launch (`followMovedFolders`).
            if !WorkspaceFolderMarker(id: copy.id, name: copy.name).write(to: folder(of: copy)) {
                workspaces.removeAll { $0.id == copy.id }
            }
        }
        for folderName in unmarked {
            adopt(folderName, as: folderName == Self.defaultName && workspace(.notes) == nil ? .notes : .make(), named: folderName)
        }
    }

    /// Lists the folder `folderName` as workspace `id`, named `name`, or its folder's name when that's blank, or else the
    /// first variant no other workspace has.
    @discardableResult
    private func adopt(_ folderName: String, as id: WorkspaceID, named name: String) -> InternalWorkspace {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? folderName : name
        let workspace = InternalWorkspace(id: id, name: availableName(name, excluding: id), folderName: folderName)
        workspaces.append(workspace)
        return workspace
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
        // The folders record their IDs and names, so a lost file is rebuilt from them, and one this write leaves stale
        // follows a folder it moved (`followMovedFolders`).
        try? file.save(registryFile)
    }

    private var registryFile: RegistryFile {
        RegistryFile(workspaces: workspaces, lastUsed: lastUsedID)
    }

    /// Sync merged a remade folder with its zone, or found nothing to merge (`remadeFolders`).
    func mergedRemadeFolder(_ id: WorkspaceID) {
        if remadeFolders.remove(id) != nil, let workspace = workspace(id) {
            mark(workspace)
        }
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
