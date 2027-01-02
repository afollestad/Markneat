import Foundation
import MarkneatAppCore
import MarkneatKit

/// Where Move To and Copy To can send a sidebar item: a folder of this window's workspace, or another workspace's top
/// level.
package struct TransferDestination: Identifiable, Hashable {
    package enum Place: Hashable {
        /// A folder of this workspace, `""` for its top level.
        case folder(String)
        /// A folder of another workspace: its top level for Move To, the one a drop from this window's sidebar lands on
        /// in another's (`WorkspaceWindowModel.drop(_:into:copying:)`).
        case workspace(WorkspaceRef, folder: String = "")
    }

    package let place: Place
    package let title: String

    package var id: Place {
        place
    }
}

/// Every folder Move To and Copy To can offer, kept for as long as what it was made from stays the same.
struct FolderDestinationCache {
    let listed: [String]
    let indexed: [String]
    let destinations: [TransferDestination]
}

/// Moving and copying sidebar items, by dragging them (`SidebarDragController`) or through Move To and Copy To, into
/// folders of this workspace or into other workspaces (`AssetAwareMover`).
extension WorkspaceWindowModel {
    /// This workspace's folders, its top level first and the rest as the sidebar lists them, for Move To and Copy To on
    /// `path`: never the item or anything inside it, and for a move, not the folder it's in. Every folder the index
    /// found, and any the sidebar lists that it doesn't (inside a symbolic link, or made a moment ago).
    package func folderDestinations(for path: String, copying: Bool) -> [TransferDestination] {
        guard reachesFolder else {
            return []
        }
        var listed: [String] = [""]
        func collect(in folder: String) {
            for node in children(of: folder) where node.kind == .folder && node.isExpandable {
                listed.append(node.relativePath)
                if tree?.isLoaded(node.relativePath) == true {
                    collect(in: node.relativePath)
                }
            }
        }
        collect(in: "")
        let parent = WorkspacePaths.parent(of: path)
        return allFolderDestinations(listed: listed, indexed: fileIndex?.folders ?? []).filter { destination in
            guard case .folder(let folder) = destination.place else {
                return false
            }
            return folder != path && !folder.hasPrefix(path + "/") && (copying || folder != parent)
        }
    }

    /// Every folder, listed or indexed, as a destination; kept until either changes, since every row's menu asks.
    private func allFolderDestinations(listed: [String], indexed: [String]) -> [TransferDestination] {
        if let cache = folderDestinationCache, cache.listed == listed, cache.indexed == indexed {
            return cache.destinations
        }
        var seen = Set(indexed)
        var folders = indexed
        for folder in listed where seen.insert(folder).inserted {
            folders.append(folder)
        }
        let destinations = folders.sorted(by: WorkspaceFileIndex.inTreeOrder).map { folder in
            TransferDestination(place: .folder(folder), title: folder.isEmpty ? "Top Level" : folder.split(separator: "/").joined(separator: " › "))
        }
        folderDestinationCache = FolderDestinationCache(listed: listed, indexed: indexed, destinations: destinations)
        return destinations
    }

    /// Every other iCloud workspace, and every folder workspace open in another window, by name. A folder workspace
    /// that holds this one, or sits inside it, isn't another place: a move there would land in this same folder.
    package var workspaceDestinations: [TransferDestination] {
        let iCloud = iCloudWorkspaces.filter { $0.id != internalID }.map { TransferDestination(place: .workspace(.internal($0.id)), title: $0.name) }
        let here = root?.canonicalFilePath
        let folders = services.windows.windowModels
            .filter { other in
                guard other !== self, other.isActive, other.internalID == nil, other.reachesFolder, let otherRoot = other.root else {
                    return false
                }
                let there = otherRoot.canonicalFilePath
                return here.map { $0 != there && !$0.hasPrefix(there + "/") && !there.hasPrefix($0 + "/") } ?? true
            }
            .map { TransferDestination(place: .workspace($0.workspace), title: $0.name) }
        return iCloud + folders.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Moves or copies `path` into `folder` of this workspace, as a drop does.
    package func transfer(_ path: String, into folder: String, copying: Bool) async {
        await transfer(path, to: .folder(folder), copying: copying)
    }

    /// Moves or copies `path` to `destination`, one transfer at a time, each after the one before: a second planned
    /// while the first runs would read paths and images the first is changing.
    /// `landings` records where it went, or what went wrong, unsaid, and reads where items moved before it in the same drop went.
    package func transfer(_ path: String, to destination: TransferDestination.Place, copying: Bool, landings: DropLandings? = nil) async {
        await holdingNaming(of: [path]) {
            // Outside the order: a relock waits for what's in it, and the prompt waits on the person.
            guard let item = try? place(of: path), await unlocksToTransfer(item, copying: copying) else {
                return
            }
            await undoably(copying ? "Copy" : "Move") { [self] in
                let move = { [self] in try? await performTransfer(path, to: destination, copying: copying, landings: landings) }
                return if let landings { await gathering(into: landings.errors, move) } else { await move() }
            }
        }
    }

    /// Moves or copies `path` now, showing what went wrong should it fail; the step that undoes it, or `nil` when
    /// nothing went. Throws `CancellationError`, having said nothing, when Cancel stopped it before anything went.
    func performTransfer(
        _ path: String,
        to destination: TransferDestination.Place,
        copying: Bool,
        leaving histories: [URL: LinkFollower.WikiHistory] = [:],
        landings: DropLandings? = nil
    ) async throws -> FileUndoStep? {
        await settleSwitching()
        guard isActive, let root, !path.isEmpty else {
            return nil
        }
        // Its row goes away, maybe before the move is done: the folder watcher can list the old folder first.
        if !copying {
            cancelRename(within: path)
        }
        let access = access(to: destination)
        defer { withExtendedLifetime(access) {} }
        // Where it goes is worked out now, after the wait: a workspace renamed meanwhile has moved its folder.
        guard let (folder, target) = resolved(destination, in: root) else {
            return reportDestinationGone(for: path, copying: copying)
        }
        let crosses = target != workspace
        let item = WorkspacePaths.url(of: path, in: root)
        let reopening = copying ? nil : noteOpen(throughLinkAt: path)
        let leavesHere = crosses && !copying || reopening != nil
        let closing = leavesHere ? openFile.flatMap { $0 == path || $0.hasPrefix(path + "/") ? $0 : nil } : nil
        guard !refusesMoving(item, copying: copying, crosses: crosses), await settleOpenFile(within: path, leaving: leavesHere) else {
            return nil
        }
        renamingFrom.insert(path)
        defer { renamingFrom.remove(path) }
        if !copying, services.iCloud.sync?.isSharedNote(item) == true {
            let step = await moveSharedNote(path, to: destination, into: folder, leaving: histories, landings: landings)
            if step == nil {
                await reopen(closing)
            }
            return step
        }
        let progress = beginItemTransfer(of: item.lastPathComponent, copying: copying)
        defer { endItemTransfer(progress) }
        let request = keepingSharedNotes(AssetAwareMover.Request(
            item: item, folder: folder, mode: copying ? .copy : .move, crossesWorkspaces: crosses, rewrites: services.sessions.rewrites,
            root: root, progress: progress.progress
        ))
        guard let outcome = try await transferred(request, reopening: closing, landings: landings) else {
            return nil
        }
        // Moved out of this workspace, what this Mac remembered of it goes, and comes back should the move be undone.
        let marks = crosses && !copying ? services.workspaceState.marks(within: path, in: workspace) : nil
        await sidebarFollows(path, to: outcome.destination, crosses: crosses, copying: copying, reopening: reopening)
        // Links elsewhere in the workspace follow a move within it, leaving what a redo's undo found, each note where it
        // is now, which the undo after it carries on; a copy leaves them on the original.
        let found = LinkFollower.histories(histories, movedFrom: item, to: outcome.destination)
        let follow = !copying && !crosses && outcome.undo != nil
            ? await followLinks(from: item, to: outcome.destination, carried: true, leaving: found, progress: followingLinks(of: progress))
            : LinkFollower.Outcome()
        reportUnrewritten(outcome.unrewritten, linking: follow.unrewritten, to: item.lastPathComponent)
        // A note it read again is as it found it now.
        let leaving = StepHistories(histories: found.merging(follow.histories) { $1 }, operation: operationsBegun.serial)
        return outcome.undo.map {
            transferUndoStep($0, of: path, to: destination, marks: marks, followed: follow.followed, leaving: leaving, landings: landings)
        }
    }

    /// The open note, when it's open through the symbolic link at `path`: the link itself, or a folder link it's inside.
    /// It closes before the link moves, and reopens after: file coordination doesn't reliably tell a session watching
    /// through a link that the link moved, which would leave it saving to the old path.
    func noteOpen(throughLinkAt path: String) -> String? {
        holdsOpenFile(path) && isLink(path) ? openFile : nil
    }

    func isLink(_ path: String) -> Bool {
        let values = try? place(of: path).resourceValues(forKeys: [.isSymbolicLinkKey])
        return values?.isSymbolicLink == true
    }

    /// Closes the note open through the link at `path`, and any picked there meanwhile, before the link is renamed;
    /// returns the last, to open again. Throws `FileUndoReported` when one's edits won't save.
    func closeNotes(throughLinkAt path: String) async throws -> String? {
        await settleSwitching()
        var closed: String?
        while let open = noteOpen(throughLinkAt: path) {
            if await !settleOpenFile(within: path, leaving: true), openFile == open {
                throw FileUndoReported()
            }
            closed = open
        }
        return closed
    }

    /// The sidebar follows `path`, transferred to `destination`: there, when it's in this workspace, the note open
    /// through a link that moved opening again (`reopening`), or gone, when it moved out.
    func sidebarFollows(_ path: String, to destination: URL, crosses: Bool, copying: Bool, reopening: String?) async {
        if !crosses, let landed = itemPath(of: destination) {
            await landedHere(path, at: landed, copying: copying)
            if let reopening {
                let reopened = Self.moved(reopening, from: path, to: landed)
                selectedPath = reopened
                await open(reopened)
            }
        } else if !copying {
            await left(path, for: destination)
        }
    }

    /// Makes `request`'s move or copy (`AssetAwareMover`), the open notes saved first, so the images it takes along are
    /// ones no note shows as typed; `nil` when it fails, said, and throwing `CancellationError` when it's cancelled
    /// through its progress. Either way the note `closed` for it to leave opens again. On a dispatch queue: following
    /// the moved notes' wiki links reads the workspace. `landings` gives where items moved before it in the same drop
    /// went, and records where it went.
    func transferred(
        _ request: AssetAwareMover.Request,
        reopening closed: String?,
        landings: DropLandings? = nil
    ) async throws -> AssetAwareMover.Outcome? {
        var request = request
        let copying = request.mode == .copy
        request.unsavedNotes = await saveOpenNotes(beforeMoving: request.item, copying: copying)
        request.earlier = landings?.moved ?? [:]
        // Within a workspace, a moved note keeps its record.
        let links = copying || request.crossesWorkspaces ? services.iCloud.sync?.linksLeaving(request.item) : nil
        do {
            let outcome = try await FileWork.onQueue { [request] in try AssetAwareMover.transfer(request) }
            landings?.record(request, landedAt: outcome.destination)
            links.map { services.iCloud.sync?.linksTravelled($0, to: outcome.destination) }
            if !copying {
                services.sketchDrafts.itemMoved(from: request.item, to: outcome.destination)
            }
            return outcome
        } catch {
            await reopen(closed)
            if error is CancellationError {
                throw error
            }
            let name = request.item.lastPathComponent
            report(WorkspaceError(copying ? "Couldn't Copy “\(name)”" : "Couldn't Move “\(name)”", error))
            return nil
        }
    }

    /// Puts back what `undo` describes, with what's kept of its notes, returning those whose links didn't go back.
    func putBack(_ undo: AssetAwareMover.Undo) async throws -> [URL] {
        let (files, rewrites, forGood) = (services.files, services.sessions.rewrites, Self.deletesForGood)
        let links = undo.mode == .move ? services.iCloud.sync?.linksLeaving(undo.destination) : nil
        // Putting a moved note's wiki links back reads the workspace (`FileWork.onQueue`).
        let unrestored = try await FileWork.onQueue { try files.undo(undo, rewrites: rewrites, forGood: forGood) }
        if undo.mode == .move {
            services.sketchDrafts.itemMoved(from: undo.destination, to: undo.item)
            links.map { services.iCloud.sync?.linksTravelled($0, to: undo.item) }
        }
        return unrestored
    }

    /// The step that transfers `path` to `destination` again, as a redo does, `reading` its note.
    func redoTransferStep(
        of path: String,
        to destination: TransferDestination.Place,
        copying: Bool,
        reading notes: [URL] = [],
        leaving: StepHistories,
        landings: DropLandings? = nil
    ) -> FileUndoStep {
        FileUndoStep(copying ? "Copy" : "Move", notes: notes) { model in
            let reported = model.errors.count
            let found = leaving.fresh(at: model.operationsBegun.serial)
            guard let step = try await model.performTransfer(path, to: destination, copying: copying, leaving: found, landings: landings) else {
                // A refusal that said nothing found the item gone; one that did, or asked about unsaved edits, was heard.
                let said = model.errors.count != reported || model.confirmation != nil
                throw said ? FileUndoReported() : FileUndoError.gone(try model.place(of: path))
            }
            return step
        }
    }

    /// Opens `closed` again, closed for a transfer that didn't go, unless another note was opened meanwhile.
    package func reopen(_ closed: String?) async {
        if let closed, openFile == nil {
            selectedPath = closed
            await open(closed)
        }
    }

    /// Saves the workspace's open notes before a note moves or goes to the Trash: it takes along the images no other note
    /// shows (`AssetAwareMover.unshared`), so what's typed in the others counts. Returns the notes whose edits still aren't
    /// on disk, anywhere (in conflict, whose file went, or out of the save's reach, as through a folder linked in): one the
    /// workspace reaches may show any image, so none goes.
    func saveOpenNotes(beforeMoving item: URL, copying: Bool = false) async -> [URL] {
        guard !copying, MarkdownFileTypes.isMarkdown(item), root != nil else {
            return []
        }
        await saveOpenNotes()
        return services.sessions.sessionsWithUnsavedChanges.map(\.url)
    }

    /// The folder `destination` names now, and the workspace it's in; `nil` for a workspace that's gone.
    private func resolved(_ destination: TransferDestination.Place, in root: URL) -> (URL, WorkspaceRef)? {
        switch destination {
        case .folder(let path):
            (WorkspacePaths.url(of: path, in: root), workspace)
        case .workspace(let other, let folder):
            services.root(of: other).map { (WorkspacePaths.url(of: folder, in: $0), other) }
        }
    }

    /// The folder access of the other workspace `destination` is in, which its window holds only while it's open.
    func access(to destination: TransferDestination.Place) -> FolderAccess? {
        guard case .workspace(let other, _) = destination else {
            return nil
        }
        return services.open(other)?.access
    }

    private func reportDestinationGone(for path: String, copying: Bool) -> FileUndoStep? {
        let name = (path as NSString).lastPathComponent
        report(WorkspaceError(copying ? "Couldn't Copy “\(name)”" : "Couldn't Move “\(name)”", message: "The workspace it was going to is gone."))
        return nil
    }

    /// Says which notes still lead where they did (`WorkspaceError.unrewritten`), after `followLinks`.
    func reportUnrewritten(_ moved: [URL], linking: [URL] = [], to item: String) {
        if let unrewritten = WorkspaceError.unrewritten(moved, linking: linking, to: item) {
            report(unrewritten)
        }
    }

    /// Saves the open file if it's `path` or inside it, so what goes is what's shown; closes it instead when it's
    /// `leaving` the workspace. `false` when edits that won't save keep it here.
    func settleOpenFile(within path: String, leaving: Bool) async -> Bool {
        guard let openFile, openFile == path || openFile.hasPrefix(path + "/") else {
            return true
        }
        if leaving {
            await closeOpenFile()
            return self.openFile.map { $0 != path && !$0.hasPrefix(path + "/") } ?? true
        }
        guard let document, let session = document.session else {
            return true
        }
        // Typing that lands while it saves goes round again, as closing a file does: only edits that won't save, not
        // ones typed meanwhile, hold the move back.
        for _ in 0..<3 {
            await document.commitPendingText()
            let generation = session.contentGeneration
            await session.save()
            if !session.hasUnsavedChanges {
                return true
            }
            if !session.hasUncommittedEdits, session.contentGeneration == generation {
                break
            }
        }
        let name = (openFile as NSString).lastPathComponent
        report(WorkspaceError("Couldn't Save “\(name)”", message: "Its edits must be saved before it can go anywhere. Try again once it saves."))
        return false
    }

    /// `path` moved, or was copied, to `landed` in this workspace: the sidebar follows it there and shows it.
    func landedHere(_ path: String, at landed: String, copying: Bool) async {
        if !copying, landed != path, let root {
            summariesFollow(from: WorkspacePaths.url(of: path, in: root), to: WorkspacePaths.url(of: landed, in: root))
            services.workspaceState.itemMoved(from: path, to: landed, in: workspace)
            services.iCloud.itemMoved(from: path, to: landed, in: workspace)
            tagIndex?.itemMoved(from: path, to: landed)
            expandedFolders = Set(expandedFolders.map { Self.moved($0, from: path, to: landed) })
            selectedPath = selectedPath.map { Self.moved($0, from: path, to: landed) }
            if let openFile {
                moveOpenFile(to: Self.moved(openFile, from: path, to: landed))
            }
            await loadMoved(from: path, to: landed)
            await reopenIfLeftBehind()
        }
        await reveal(folder: WorkspacePaths.parent(of: landed), opening: !services.workspaceState.isPinned(landed, in: workspace))
        // A moved folder's open subfolders are listed under their new paths.
        await loadTree()
    }

    /// A file opened at its old path once the move had left it there (picked mid-move, while a big folder's notes were
    /// still being rewritten) has a session that failed, or never followed: it opens again where it is now.
    func reopenIfLeftBehind() async {
        guard let root, let openFile, let session = document?.session,
              session.url.canonicalFilePath != WorkspacePaths.url(of: openFile, in: root).canonicalFilePath else {
            return
        }
        await closeOpenFile()
        guard self.openFile == nil else {
            return
        }
        selectedPath = openFile
        await open(openFile)
    }

    /// The lines kept of an item's files follow it, to another workspace too, where a lock would miss them at `old`.
    func summariesFollow(from old: URL, to new: URL) {
        // `old` is gone, but not the folder it was in, which `realPath` leaves unresolved should it be a link.
        let folder = FileTreeLister.realPath(of: old.deletingLastPathComponent().resolvingSymlinksInPath())
        services.summaries.itemMoved(from: (folder as NSString).appendingPathComponent(old.lastPathComponent), to: FileTreeLister.realPath(of: new))
    }

    /// `path` moved out of this workspace, to `destination`.
    private func left(_ path: String, for destination: URL) async {
        if let root {
            summariesFollow(from: WorkspacePaths.url(of: path, in: root), to: destination)
        }
        forgetItem(path)
        await load(WorkspacePaths.parent(of: path))
    }
}

extension WorkspaceWindowModel {
    /// The session followed its file to `url`. A move within the workspace keeps it open under its new path; one out of
    /// the workspace closes it here. A new name someone gave it outside Markneat ends auto-naming, as renaming it in
    /// the sidebar does.
    func openFileMoved(to url: URL) {
        guard root != nil, let old = openFile else {
            return
        }
        guard !isFileAlone || followedFileAlone(to: url) else {
            return
        }
        guard let root, let path = itemPath(of: url), !path.isEmpty else {
            if openFileURL.map({ FileManager.default.fileExists(atPath: $0.path) }) == true {
                // Another note took its name while the app was in the background, and any pin there is that one's.
                services.workspaceState.forgetMarks(of: [old], in: workspace)
                services.workspaceState.update(workspace) { state in
                    state.selectedFile = state.selectedFile == old ? nil : state.selectedFile
                    state.recentFiles.removeAll { $0 == old }
                }
            } else {
                services.workspaceState.itemRemoved(old, in: workspace)
            }
            // Or a note there later would be the selected one, with nothing open.
            selectedPath = selectedPath == old ? nil : selectedPath
            Task { await closeOpenFile() }
            return
        }
        moveOpenFile(to: path)
        if selectedPath == old {
            selectedPath = path
        }
        let oldRealPath = openFileRealPath
        openFileRealPath = FileTreeLister.realPath(of: url)
        services.workspaceState.itemMoved(from: old, to: path, in: workspace)
        // By real paths, as a link isn't followed to a folder that's gone.
        let isLinkedIn = [oldRealPath, openFileRealPath].compactMap(\.self).contains {
            WorkspacePaths.relativePath(of: URL(fileURLWithPath: $0), in: root) == nil
        }
        if isLinkedIn || services.workspaceState.isPinned(path, in: workspace) {
            // The monitor hears nothing of a folder linked in from outside, and its listing may have landed before the pin
            // moved, leaving the copy on the old path.
            Task { await loadMovedOpenFile(from: old, to: path) }
        }
        services.iCloud.itemMoved(from: old, to: path, in: workspace, made: false)
        // Moved by another app too: its editor's tags and task count follow it.
        tagIndex?.itemMoved(from: old, to: path)
        openFileSummaryMoved(from: oldRealPath)
        let isOwnRename = ([old] + WorkspacePaths.ancestors(of: old)).contains(where: renamingFrom.contains)
        if !isOwnRename, (old as NSString).lastPathComponent != url.lastPathComponent {
            services.workspaceState.setAutoNamed(false, path, in: workspace)
        }
    }
}
