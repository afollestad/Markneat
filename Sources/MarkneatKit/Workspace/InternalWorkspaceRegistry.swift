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
    public internal(set) var lastUsedID: WorkspaceID = .notes
    @ObservationIgnored let directory: URL
    @ObservationIgnored private let syncDirectory: URL
    @ObservationIgnored private let file: StateFile<RegistryFile>
    @ObservationIgnored private let trash: any FileTrashing
    /// The file number of the folder each listed workspace has here, saved once that folder merged (`remadeFolders`).
    @ObservationIgnored private var folders: [WorkspaceID: UInt64] = [:]
    /// Listed workspaces with another folder at launch than the one the list has for them: one made again, empty, for one
    /// moved out of `Workspaces/`, or any put in its place, as one made in Finder, a backup's, or one it had before. Sync
    /// merges each with its zone instead of taking every file it lacks for deleted (`WorkspaceSync.reconcile`), however many
    /// launches that takes, as while workspaces don't sync. A first launch's Notes is one, as is each after a lost list.
    @ObservationIgnored private(set) var remadeFolders: Set<WorkspaceID> = []
    /// When the person last deleted each workspace here, one back since included: a list that only lacks a workspace is an
    /// older one, put back (`WorkspaceSync.isGone`).
    @ObservationIgnored private(set) var deletions: [WorkspaceID: Date] = [:]
    /// Told of each workspace the person creates, renames, or deletes here, for sync to send (`WorkspaceSync`); never of
    /// a change sync applies through its own entry points (`InternalWorkspaceRegistry+Sync.swift`).
    @ObservationIgnored var onLocalChange: ((WorkspaceRegistryChange) -> Void)?

    public init(profile: AppStorageProfile) {
        directory = profile.workspacesDirectory
        syncDirectory = profile.syncDirectory
        file = StateFile(url: profile.workspaceRegistryURL)
        trash = profile.trash
        take(file.load())
    }

    /// Whether the list is yet to be read: `workspaces` then holds what the folders record.
    package var isUnread: Bool {
        file.isUnread
    }

    /// Takes the list once a file unread at launch reads.
    public func readAgain() {
        file.readAgain(take)
    }

    private func take(_ stored: RegistryFile?) {
        guard !file.isUnread else {
            listRecordedFolders()
            return
        }
        if stored?.skippedEntries == true {
            // The rewrite below drops what this version couldn't read, perhaps a newer version's workspaces.
            UndecodableFileBackup.preserve(file.url)
        }
        workspaces = stored?.workspaces ?? []
        folders = stored?.folderNumbers ?? [:]
        deletions = stored?.deletionDates ?? [:]
        if let home = stored?.home, home != StorageHome.number(of: self.home), home == StorageHome.saved(in: syncDirectory) {
            takeCopiedFolders()
        }
        // Before the list says so too: sync may be off, and a list put back from the place before must not match.
        try? StorageHome.save(in: syncDirectory)
        removeAbandonedImports()
        followMovedFolders()
        adoptUnlistedFolders()
        if workspaces.isEmpty {
            createDefaultWorkspace()
        }
        for workspace in workspaces {
            if !holdsItsFolder(workspace) {
                remadeFolders.insert(workspace.id)
            }
            try? FileManager.default.createDirectory(at: folder(of: workspace), withIntermediateDirectories: true)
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
        readAgain()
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
        readAgain()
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
        readAgain()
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
        try remove(id, forGood: true)
        onLocalChange?(.deleted(id))
    }

    /// Moves the workspace's folder to the Trash, wherever in `Workspaces/` it went outside Markneat, and forgets it,
    /// telling no one. A folder at its path that doesn't record it stays; one it moved to would bring it back at the next
    /// launch (`adoptUnlistedFolders`).
    func remove(_ id: WorkspaceID, forGood: Bool = false) throws {
        readAgain()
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
        folders[id] = nil
        if forGood {
            // Later than the last one whatever the clock says, or sync would take it for that one, undone since.
            deletions[id] = max(Date(), deletions[id]?.addingTimeInterval(1) ?? .distantPast)
        }
        if lastUsedID == id {
            lastUsedID = workspaces[0].id
        }
        persist()
    }

    public func markUsed(_ id: WorkspaceID) {
        readAgain()
        guard id != lastUsedID, workspace(id) != nil else {
            return
        }
        lastUsedID = id
        persist()
    }

    /// Holds the list, the workspaces' folders and what sync keeps of them.
    private var home: URL {
        directory.deletingLastPathComponent()
    }

    func folder(of workspace: InternalWorkspace) -> URL {
        directory.appendingPathComponent(workspace.folderName, isDirectory: true)
    }

    /// Takes the folder at `workspace`'s path as its own, and records its ID and name there. Whatever makes or moves a
    /// workspace's folder calls it: sync leaves any other folder there be (`intactDirectory`).
    func mark(_ workspace: InternalWorkspace) {
        let folder = folder(of: workspace)
        folders[workspace.id] = StorageHome.number(of: folder)
        let marker = WorkspaceFolderMarker(id: workspace.id, name: workspace.name)
        if WorkspaceFolderMarker.read(from: folder) != marker {
            marker.write(to: folder)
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

    /// Points each listed workspace whose folder is elsewhere in `Workspaces/` at it (`recordedFolder`), named as it records:
    /// after a rename whose list never saved, or folders renamed in Finder, in a chain or a swap. Otherwise another's folder
    /// would be marked as its own. One whose path holds another's folder, its own recorded nowhere, gets a new folder, which
    /// merges with its zone (`remadeFolders`); the other's is adopted as the workspace it records, unless another here has
    /// that ID.
    private func followMovedFolders() {
        for index in workspaces.indices {
            let workspace = workspaces[index]
            guard let moved = recordedFolder(of: workspace), moved.lastPathComponent != workspace.folderName else {
                continue
            }
            let recorded = WorkspaceFolderMarker.read(from: moved)?.name ?? ""
            let name = recorded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? workspace.name : recorded
            workspaces[index].folderName = moved.lastPathComponent
            workspaces[index].name = availableName(name, excluding: workspace.id)
        }
        // Its path holds another's folder, its own recorded nowhere: a new one is made, which merges (`remadeFolders`).
        for index in workspaces.indices {
            if let marker = WorkspaceFolderMarker.read(from: folder(of: workspaces[index])), marker.id != workspaces[index].id {
                workspaces[index].folderName = uniqueFolderName(for: workspaces[index].name, excluding: nil)
            }
        }
    }

    /// Takes each folder as its workspace's own though its file number is another, as after a device's restore or a move to a
    /// new Mac: merged, notes deleted or moved on other devices since would come back. Only when what sync keeps came along
    /// (`StorageHome`), as newer records would take every note made since for deleted.
    private func takeCopiedFolders() {
        for workspace in workspaces where folders[workspace.id] != nil {
            let folder = folder(of: workspace)
            folders[workspace.id] = WorkspaceFolderMarker.read(from: folder)?.id == workspace.id ? StorageHome.number(of: folder) : nil
        }
    }

    /// Whether the folder at `workspace`'s path is the one it has (`folders`), not one put there since, though that may record
    /// it too. At launch, its own takes over from that one if it's still in `Workspaces/` (`followMovedFolders`); otherwise
    /// that one stays, and merges (`remadeFolders`).
    private func holdsItsFolder(_ workspace: InternalWorkspace) -> Bool {
        folders[workspace.id].map { $0 == StorageHome.number(of: folder(of: workspace)) } ?? false
    }

    /// `workspace`'s own folder, wherever in `Workspaces/` it is, or else one that records it, the one at its path first.
    private func recordedFolder(of workspace: InternalWorkspace) -> URL? {
        let all = ([workspace.folderName] + folderNames()).map { directory.appendingPathComponent($0, isDirectory: true) }
        let own = folders[workspace.id].flatMap { number in all.first { StorageHome.number(of: $0) == number } }
        return own ?? all.first { WorkspaceFolderMarker.read(from: $0)?.id == workspace.id }
    }

    /// The folders in `Workspaces/`, by name, sorted, but hidden ones (an import's, a case-only rename's).
    func folderNames() -> [String] {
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
    func adopt(_ folderName: String, as id: WorkspaceID, named name: String) -> InternalWorkspace {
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
        let merged = folders.filter { !remadeFolders.contains($0.key) }
        return RegistryFile(workspaces: workspaces, lastUsed: lastUsedID, folders: merged, home: StorageHome.number(of: home), deletions: deletions)
    }

    /// Sync merged a remade folder with its zone, or found nothing to merge (`remadeFolders`).
    func mergedRemadeFolder(_ id: WorkspaceID) {
        if remadeFolders.remove(id) != nil {
            persist()
        }
    }

    static func isOrderedBefore(_ lhs: InternalWorkspace, _ rhs: InternalWorkspace) -> Bool {
        lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}
