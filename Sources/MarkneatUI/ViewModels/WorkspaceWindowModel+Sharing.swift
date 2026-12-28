import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit

/// The toolbar's Share, the system's share sheet over the open note, and the sidebar's marks on shared notes.
extension WorkspaceWindowModel {
    /// Whom the note at `node` is shared with, for its mark in the sidebar.
    func sharedAudience(for node: FileTreeNode) -> ShareAudience? {
        services.iCloud.sharedAudience(of: node.relativePath, in: workspace)
    }

    /// What moving `path` to the Trash asks instead of whether to (`AppServices.trashStopsSharing`).
    func trashStopsSharing(_ path: String) -> (message: String, detail: String)? {
        services.trashStopsSharing(path, in: workspace, words: PlatformWords.trashWords)
    }

    /// Shows the share sheet over the open note, saved first, at `anchor`.
    /// A locked note nobody has yet takes unlocking first, and a warning (`warns`) that it asks people for the account's password.
    package func shareOpenFile(anchor: SharingAnchor? = nil, warns: Bool = true) async {
        guard let path = openFile else {
            return
        }
        // The note doesn't read as locked until it's done, and would go without the warning.
        await locking?.value
        guard !isPreparingShare, openFile == path, let session = document?.session else {
            return
        }
        let url = session.url
        if session.isShut, !isShared(path) {
            guard await unlocks(url, to: "Unlock this note to share it."), openFile == path else {
                return
            }
        }
        if warns, warnsOfSharing(path) {
            notesPrompt.sharingAnchor = anchor
            confirmation = .shareLockedNote(path)
            return
        }
        isPreparingShare = true
        defer {
            isPreparingShare = false
        }
        await saveOpenNotes()
        guard openFile == path, let provider = NSItemProvider(contentsOf: url) else {
            return
        }
        var extras = exportExtras
        switch services.iCloud.sharingAvailability(ofNoteAt: path, in: workspace) {
        case .available:
            guard case .internal(let id) = workspace else {
                return
            }
            do {
                try await registerShare(ofNoteAt: path, in: id, on: provider)
            } catch {
                // Sending a copy and the exports still work offline.
                extras.insert(.unavailable(error.localizedDescription), at: 0)
            }
        case .unavailable(let reason):
            extras.insert(.unavailable(reason), at: 0)
        }
        // A shared note's share was fetched meanwhile, while another note could open or the window close.
        guard openFile == path, isActive else {
            return
        }
        editor.system.showSharingPicker(provider, extras: extras, in: hostWindow, anchor: anchor) { [weak self] extra in
            self?.chose(extra)
        }
    }

    private func registerShare(ofNoteAt path: String, in id: WorkspaceID, on provider: NSItemProvider) async throws {
        let leftOut = try await services.iCloud.registerShare(
            ofNoteAt: path, in: id, on: provider,
            documents: { await self.sharingDocuments() },
            leftOut: { [weak self] names in Task { await self?.tellLeftOut(names, of: path) } }
        )
        if !leftOut.isEmpty {
            await tellLeftOut(leftOut, of: path)
        }
    }

    /// As File's Export items: until a large note has parsed, there's nothing to export.
    private var exportExtras: [SharingExtra] {
        guard let session = document?.session, session.phase == .ready, !session.isShut else {
            return []
        }
        return PlatformWords.sharesPrint ? [.exportPDF, .exportHTML, .print] : [.exportPDF, .exportHTML]
    }

    /// Whether `path` is a locked note of this account's that nobody has yet.
    private func warnsOfSharing(_ path: String) -> Bool {
        document?.session?.isProtected == true && !isShared(path)
    }

    /// Either way, by this account or with it: its share needs nothing of its text.
    private func isShared(_ path: String) -> Bool {
        services.iCloud.isReceivedNote(at: path, in: workspace) || services.iCloud.sharedAudience(of: path, in: workspace) != nil
    }

    /// Goes on with the share a warning held up.
    package func confirmShareLockedNote() async {
        let anchor = notesPrompt.sharingAnchor
        notesPrompt.sharingAnchor = nil
        await shareOpenFile(anchor: anchor, warns: false)
    }

    /// The notes whose edits still aren't on disk after saving this workspace's, as a note is shared.
    func sharingDocuments() async -> SharingDocuments {
        await saveOpenNotes()
        return SharingDocuments(unsavedNotes: services.sessions.sessionsWithUnsavedChanges.map(\.url), rewrites: services.sessions.rewrites)
    }

    /// Names the files, one for each, that the new share of the note at `path` goes without, once the share sheet lets go of
    /// the window.
    func tellLeftOut(_ names: [String], of path: String) async {
        let (system, window) = (editor.system, hostWindow)
        if let window, await !system.sheetsClose(in: window) {
            return
        }
        let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        let list = counts.sorted { $0.key < $1.key }.map { $0.value == 1 ? "“\($0.key)”" : "“\($0.key)” (\($0.value) files)" }
        let note = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        // A new name: one that someone else linked stays theirs, and a file already in the folder isn't copied again.
        await system.showNotice(
            names.count == 1 ? "A File Wasn't Shared" : "Some Files Weren't Shared",
            detail: "The people you share “\(note)” with don't get \(list.joined(separator: ", ")). Markneat leaves out files that are "
                + "hidden, outside the workspace, larger than 50 MB, linked by a full path, or that someone else may have linked. To share a "
                + "smaller one, put a copy with a new name in the note's folder, then add that to the note.",
            in: window
        )
    }

    private func chose(_ extra: SharingExtra) {
        switch extra {
        case .unavailable(let reason):
            show(WorkspaceError("Can't Share with People", message: reason))
        case .exportPDF:
            Task { await exportPDF() }
        case .exportHTML:
            Task { await exportHTML() }
        case .print:
            Task { await printDocument() }
        }
    }
}
