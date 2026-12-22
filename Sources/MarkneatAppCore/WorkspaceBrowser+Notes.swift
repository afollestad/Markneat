import Foundation
import MarkneatKit

extension WorkspaceBrowser {
    /// Shows `path`, letting go of the note shown before, or holds the one showing it already for another screen; `nil`
    /// when it can't be opened.
    @discardableResult
    package func open(_ path: String) -> NoteEditor? {
        if let note, note.path == path {
            note.holders += 1
            return note
        }
        guard isActive, let root, case .session(let session) = claim(path, in: root) else {
            return nil
        }
        let allowsRemoteImages = services.workspaceState.allowsRemoteImages(path, in: workspace)
        let opened = NoteEditor(
            path: path, session: session, allowsRemoteImages: allowsRemoteImages, keys: services.sessions.keys, notes: services.notes
        )
        follow(opened)
        return opened
    }

    /// Shows `note` again, where it moved, as its screen comes back after another note took its place; `false` when it
    /// can't be opened.
    package func reopen(_ note: NoteEditor) -> Bool {
        if self.note === note {
            note.holders += 1
            return true
        }
        guard isActive, !note.isGone, let root, case .session(let session) = claim(note.path, in: root) else {
            return false
        }
        note.attach(session, allowsRemoteImages: services.workspaceState.allowsRemoteImages(note.path, in: workspace))
        follow(note)
        return true
    }

    /// Lets `note` go once no screen holds it, unless another took its place.
    package func close(_ note: NoteEditor) {
        guard self.note === note else {
            return
        }
        note.holders -= 1
        guard note.holders == 0 else {
            return
        }
        self.note = nil
        Task.immediate { await letGo(note) }
    }

    /// Where `destination`, a link in `note`, goes: a note in this workspace, other than `note` itself, or the web.
    package func link(_ destination: String, in note: NoteEditor) -> NoteLink? {
        switch LinkTarget(destination: destination, document: note.url) {
        case .markdownFile(let file):
            guard let root, let path = WorkspacePaths.relativePath(of: file, in: root), !path.isEmpty, path != note.path else {
                return nil
            }
            return .note(path)
        case .web(let url):
            return .web(url)
        case .file, .confirm, .none:
            return nil
        }
    }

    package func allowRemoteImages(in note: NoteEditor) {
        services.workspaceState.allowRemoteImages(note.path, in: workspace)
        note.remoteImagesAllowed()
    }

    func letGo(_ note: NoteEditor) async {
        note.stop()
        await services.letGo(note.session, by: owner, access: rootAccess)
    }

    /// Lets `note` go for good: it was trashed or moved out of the workspace.
    func lose(_ note: NoteEditor) async {
        note.isGone = true
        if self.note === note {
            self.note = nil
        }
        await letGo(note)
    }

    private func claim(_ path: String, in root: URL) -> DocumentSessionRegistry.Claim {
        noteOpened(path)
        if let previous = note {
            note = nil
            // At once: a release left for later would close the session a claim of the same file took meanwhile.
            Task.immediate { await letGo(previous) }
        }
        return services.sessions.claim(WorkspacePaths.url(of: path, in: root), by: owner)
    }

    private func follow(_ opened: NoteEditor) {
        note = opened
        let workspace = workspace
        opened.start { [weak self, weak opened] url in
            guard let self, let opened else {
                return
            }
            noteMoved(opened, to: url)
        } shareLock: { [weak self, weak opened] in
            opened.flatMap { self?.services.iCloud.receivedNote(at: $0.path, in: workspace)?.shareLock }
        }
    }

    private func noteMoved(_ note: NoteEditor, to url: URL) {
        guard let root, let path = WorkspacePaths.relativePath(of: url, in: root), !path.isEmpty else {
            Task.immediate { await lose(note) }
            return
        }
        note.path = path
    }
}

/// Where a link in a note goes from the watch.
package enum NoteLink: Equatable {
    /// A note in the workspace, by its path there.
    case note(String)
    case web(URL)
}
