import Foundation
import MarkneatAppCore
import MarkneatKit

/// The item a sidebar drag carries on the pasteboard once it leaves the list (`SidebarPasteboard`), which the sidebar it
/// lands on reads back to find the window it came from.
package struct SidebarDraggedItem: Codable, Equatable {
    /// This run of the app, which a drag names so another (Markneat beside Markneat Dev, or this one relaunched) never
    /// takes it for one of its own windows' items.
    package static let thisLaunch = UUID()

    let launch: UUID
    package let workspace: WorkspaceRef
    package let path: String

    package init(launch: UUID, workspace: WorkspaceRef, path: String) {
        self.launch = launch
        self.workspace = workspace
        self.path = path
    }
}

/// What a drop onto the sidebar brings: the item a sidebar of this app dragged out of its list, if it was one, and the
/// files on the pasteboard, which Finder and other apps give too.
package struct SidebarDropPayload: Equatable {
    package var item: SidebarDraggedItem?
    package var files: [URL] = []

    package init(item: SidebarDraggedItem? = nil, files: [URL] = []) {
        self.item = item
        self.files = files
    }
}

/// Where a drop's items went as each moved, by where it was, which the ones after it read (`AssetAwareMover.Request.earlier`):
/// a note dropped with the folder of images it shows, moved first under a new name, still shows them. Shared by every
/// step of one drop, its redos too, which each record where they go again before the next reads it.
@MainActor
package final class DropLandings {
    private(set) var moved: [URL: URL] = [:]
    let errors = GatheredErrors()

    /// `request`'s item landed at `destination`; nothing changes for a copy, which leaves it where it was.
    func record(_ request: AssetAwareMover.Request, landedAt destination: URL) {
        if request.mode == .move {
            record(request.item, movedTo: destination)
        }
    }

    func record(_ item: URL, movedTo destination: URL) {
        moved[item.standardizedFileURL] = destination
    }
}

/// One item of a drop, by which window moves it.
package enum DroppedItem: Equatable {
    /// This workspace's, by its path.
    case here(String)
    /// Another window's workspace's, by its path there: that window moves it, as its own Move To would.
    case there(WorkspaceWindowModel, String)
    /// Outside every open workspace: from Finder or another app.
    case outside(URL)

    package static func == (lhs: DroppedItem, rhs: DroppedItem) -> Bool {
        switch (lhs, rhs) {
        case let (.here(lhs), .here(rhs)): lhs == rhs
        case let (.there(lhsModel, lhs), .there(rhsModel, rhs)): lhsModel === rhsModel && lhs == rhs
        case let (.outside(lhs), .outside(rhs)): lhs == rhs
        default: false
        }
    }
}

/// Drops onto the sidebar from outside its own drag (`SidebarDragController+NativeDrags.swift`): files from Finder or another
/// app, and items dragged from another window's sidebar, or out of this one's list and back.
extension WorkspaceWindowModel {
    /// `payload`'s items, each by the window that moves it; `nil` when nothing of it can go here: the workspace isn't
    /// showing, an item holds the workspace's own folder, or another open window's that it would take along.
    package func droppedItems(_ payload: SidebarDropPayload) -> [DroppedItem]? {
        guard isActive, let root else {
            return nil
        }
        let otherRoots = services.windows.windowModels.filter { $0 !== self && $0.isActive }.compactMap(\.root)
        // An item a window of this run dragged, by the path it has there, which a file's URL can't give for one inside a
        // folder linked in; unless that window has gone since.
        if let item = payload.item, item.launch == SidebarDraggedItem.thisLaunch {
            if item.workspace == workspace {
                return [.here(item.path)]
            }
            if let source = services.windows.windowModel(for: item.workspace), source.isActive, let sourceRoot = source.root {
                let url = WorkspacePaths.url(of: item.path, in: sourceRoot)
                guard !Self.holds(url, root) else {
                    return nil
                }
                // One this workspace holds too is one of its own, so links here follow it.
                if let path = itemPath(of: url), !path.isEmpty {
                    return [.here(path)]
                }
                return otherRoots.contains { Self.holds(url, $0) } ? nil : [.there(source, item.path)]
            }
        }
        var items: [DroppedItem] = []
        for url in payload.files {
            guard !Self.holds(url, root) else {
                return nil
            }
            let item = droppedItem(at: url)
            if case .here = item {
            } else if otherRoots.contains(where: { Self.holds(url, $0) }) {
                return nil
            }
            items.append(item)
        }
        return items.isEmpty ? nil : items
    }

    /// Whether `item` is `folder` or holds it, which can't go inside itself.
    private static func holds(_ item: URL, _ folder: URL) -> Bool {
        let item = item.canonicalFilePath
        let folder = folder.canonicalFilePath
        // The startup disk's path already ends in its slash.
        return item == folder || folder.hasPrefix(item.hasSuffix("/") ? item : item + "/")
    }

    /// The item at `url`, by the window whose workspace holds it, which moves it: this one first, so links here follow
    /// it even when another window's workspace holds this one.
    private func droppedItem(at url: URL) -> DroppedItem {
        if let path = itemPath(of: url), !path.isEmpty {
            return .here(path)
        }
        for other in services.windows.windowModels where other !== self && other.isActive {
            if let path = other.itemPath(of: url), !path.isEmpty {
                return .there(other, path)
            }
        }
        return .outside(url)
    }

    /// Whether `item` and `folder` are on one volume, where Finder's rules move rather than copy a drop.
    package nonisolated static func areOnOneVolume(_ item: URL, _ folder: URL) -> Bool {
        let key = URLResourceKey.volumeIdentifierKey
        guard let lhs = (try? item.resourceValues(forKeys: [key]))?.volumeIdentifier,
              let rhs = (try? folder.resourceValues(forKeys: [key]))?.volumeIdentifier else {
            return false
        }
        return lhs.isEqual(rhs)
    }

    /// Where `item` is on disk now.
    package func url(of item: DroppedItem) -> URL? {
        switch item {
        case .here(let path):
            root.map { WorkspacePaths.url(of: path, in: $0) }
        case .there(let other, let path):
            other.root.map { WorkspacePaths.url(of: path, in: $0) }
        case .outside(let url):
            url
        }
    }

    /// Drops `items` into `folder`, moving or copying each: this workspace's own and those from outside every workspace
    /// as one step of this window's undo; another window's through that window, and its undo, as its Move To would,
    /// since its open note and what it remembers of the item go with it.
    package func drop(_ items: [DroppedItem], into folder: String, copying: Bool) async {
        guard let root else {
            return
        }
        let landings = DropLandings()
        let ordered = inDropOrder(items)
        await takeTheirs(ordered, into: folder, of: root, copying: copying, landings: landings)
        let mine = ordered.filter { item in
            if case .there = item { false } else { true }
        }
        if !mine.isEmpty, await unlocksToDrop(mine, copying: copying) {
            await take(mine, into: folder, copying: copying, landings: landings)
        }
        landings.errors.show(copying ? "Copy" : "Move")
    }

    /// Drops `mine`, none of them another window's, as one step.
    private func take(_ mine: [DroppedItem], into folder: String, copying: Bool, landings: DropLandings) async {
        let name = copying ? "Copy" : "Move"
        await undoably(name) { [self] in
            var steps: [FileUndoStep] = []
            await gathering(into: landings.errors) {
                for item in mine {
                    do {
                        let step: FileUndoStep? = switch item {
                        case .here(let path): try await performTransfer(path, to: .folder(folder), copying: copying, landings: landings)
                        case .outside(let url): try await performImport(url, into: folder, copying: copying, landings: landings)
                        case .there: nil
                        }
                        steps.append(contentsOf: step.map { [$0] } ?? [])
                    } catch {
                        // Cancel stops the rest; what went already stays, and undoes.
                        return
                    }
                }
            }
            return FileUndoStep.together(name, steps)
        }
    }

    /// The items of `items` other windows show, each through its own.
    private func takeTheirs(_ items: [DroppedItem], into folder: String, of root: URL, copying: Bool, landings: DropLandings) async {
        // Their lists take the keyboard first, so Edit ▸ Undo there reaches the steps, as after their own drags.
        for case .there(let other, _) in items {
            other.wantsListFocus = .always
        }
        var tookTheirs = false
        for case .there(let other, let path) in items {
            // A folder here that the other workspace holds too is one of its own: links there follow the move.
            let landing = WorkspacePaths.url(of: folder, in: root)
            let place = other.root.flatMap { WorkspacePaths.relativePath(of: landing, in: $0) }
            let target = place.map { .folder($0) } ?? TransferDestination.Place.workspace(workspace, folder: folder)
            await other.transfer(path, to: target, copying: copying, landings: landings)
            tookTheirs = true
        }
        if tookTheirs {
            // Shown here as this window's own drops are.
            await reveal(folder: folder)
        }
    }

    /// `items` as a drop takes them: one inside another goes with that one, never on its own; and what isn't a note
    /// before the notes, so a note finds the images and folders it shows where they land rather than copying them in
    /// beside it, with the dropped ones then set apart under new names. Otherwise as they came. Each by its own name in
    /// its folder's real path, as a symbolic link moves as itself, not what it leads to.
    private func inDropOrder(_ items: [DroppedItem]) -> [DroppedItem] {
        let paths = items.map { item in
            url(of: item).map { ($0.deletingLastPathComponent().canonicalFilePath as NSString).appendingPathComponent($0.lastPathComponent) }
        }
        let all = Set(paths.compactMap { $0 })
        let kept = items.indices.compactMap { index -> DroppedItem? in
            guard let path = paths[index] else {
                return nil
            }
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count > 1 {
                if all.contains(folder) {
                    return nil
                }
                folder = (folder as NSString).deletingLastPathComponent
            }
            return items[index]
        }
        let isNote = { [self] (item: DroppedItem) in url(of: item).map(MarkdownFileTypes.isMarkdown) == true }
        return kept.filter { !isNote($0) } + kept.filter(isNote)
    }

    private func unlocksToDrop(_ items: [DroppedItem], copying: Bool) async -> Bool {
        for item in items {
            let isImport = if case .outside = item { true } else { false }
            if let url = url(of: item), await !unlocksToTransfer(url, copying: copying, isImport: isImport) {
                return false
            }
        }
        return true
    }

    /// Moves or copies `url`, from outside every open workspace, into `folder`, as one from another workspace goes: the
    /// images its notes show from outside it come as copies, and links to other files stay as written. The step that
    /// undoes it, or `nil` when nothing went; throws `CancellationError`, having said nothing, when Cancel stopped it.
    func performImport(_ url: URL, into folder: String, copying: Bool, landings: DropLandings? = nil) async throws -> FileUndoStep? {
        await settleSwitching()
        guard isActive, let root else {
            return nil
        }
        let progress = beginItemTransfer(of: url.lastPathComponent, copying: copying)
        defer { endItemTransfer(progress) }
        var request = AssetAwareMover.Request(
            item: url, folder: WorkspacePaths.url(of: folder, in: root), mode: copying ? .copy : .move, crossesWorkspaces: true,
            rewrites: services.sessions.rewrites, progress: progress.progress
        )
        request.reserved = services.iCloud.sync?.linkedNames(around: request.folder)
        guard let outcome = try await transferred(request, reopening: nil, landings: landings) else {
            return nil
        }
        if let landed = itemPath(of: outcome.destination) {
            await landedHere(landed, at: landed, copying: true)
        }
        reportUnrewritten(outcome.unrewritten, to: url.lastPathComponent)
        return outcome.undo.map { importUndoStep($0, of: url, into: folder, landings: landings) }
    }

    /// Undoes an import `undo` describes, and does it again: a move goes back where it came from, a copy to the Trash.
    private func importUndoStep(_ undo: AssetAwareMover.Undo, of url: URL, into folder: String, landings: DropLandings?) -> FileUndoStep {
        let copying = undo.mode == .copy
        return FileUndoStep(copying ? "Copy" : "Move", notes: undo.readNotes) { model in
            try await model.undoImport(undo)
            return FileUndoStep(copying ? "Copy" : "Move", notes: undo.landedLocked ? [] : [url]) { model in
                let reported = model.errors.count
                guard let step = try await model.performImport(url, into: folder, copying: copying, landings: landings) else {
                    // One refused before it moved anything has said nothing, as a workspace whose folder went.
                    throw model.errors.count != reported ? FileUndoReported() : FileUndoError.gone(url)
                }
                return step
            }
        }
    }

    /// Takes what an import landed back out: saved first if it's open, then closed, as it leaves the workspace. Edits
    /// that won't save keep everything as it is.
    private func undoImport(_ undo: AssetAwareMover.Undo) async throws {
        await settleSwitching()
        guard root != nil else {
            throw FileUndoError.gone(undo.destination)
        }
        await saveOpenNotes(within: [undo.destination.deletingLastPathComponent()])
        let landed = itemPath(of: undo.destination)
        if let landed {
            cancelRename(within: landed)
        }
        let closing = landed.flatMap { landed in openFile.flatMap { $0 == landed || $0.hasPrefix(landed + "/") ? $0 : nil } }
        if let landed, !(await settleOpenFile(within: landed, leaving: true)) {
            throw FileUndoReported()
        }
        let files = services.files
        let rewrites = services.sessions.rewrites
        let unrestored: [URL]
        do {
            unrestored = try await FileWork.onQueue { try files.undo(undo, rewrites: rewrites) }
        } catch {
            await reopen(closing)
            throw error
        }
        if undo.mode == .move {
            services.sketchDrafts.itemMoved(from: undo.destination, to: undo.item)
        }
        if let landed {
            forgetItem(landed)
            await load(WorkspacePaths.parent(of: landed))
        }
        reportUnrestored(unrestored, to: undo.destination.lastPathComponent)
    }
}

extension FileUndoStep {
    /// `steps`, done together in this order as one drop did them, as one step: undone the other way round, each giving
    /// back its own step, which go together in the order they ran, so the step back undoes them the other way round in
    /// its turn, and two items one shares an image or a name with the other always go as they first went. `nil` for
    /// none; one stays itself. Cancel partway (a redone copy's) keeps what went as the step back, as Cancel does a drop.
    static func together(_ name: String, _ steps: [FileUndoStep]) -> FileUndoStep? {
        guard steps.count > 1 else {
            return steps.first
        }
        return FileUndoStep(name, notes: steps.flatMap(\.notes)) { model in
            let errors = GatheredErrors()
            defer { errors.show(name) }
            var back: [FileUndoStep] = []
            for step in steps.reversed() {
                guard let run = step.run else {
                    continue
                }
                do {
                    back.append(try await model.gathering(into: errors) { try await run(model) })
                } catch is CancellationError where !back.isEmpty {
                    break
                }
            }
            return together(name, back) ?? FileUndoStep(name)
        }
    }
}
