import MarkneatEditorCore
import MarkneatKit

/// The toolbar's Share, the system's share sheet over the open note, and the sidebar's marks on shared notes.
extension WorkspaceWindowModel {
    /// Whom the note at `node` is shared with, for its mark in the sidebar.
    func sharedAudience(for node: FileTreeNode) -> ShareAudience? {
        services.iCloud.sharedAudience(of: node.relativePath, in: workspace)
    }

    /// What moving `path` to the Trash asks instead of whether to, when it holds notes this person shares: whether to stop
    /// sharing them, which is all sync would ask next.
    func trashStopsSharing(_ path: String) -> (message: String, detail: String)? {
        let shared = services.iCloud.sharedNotes(at: path, in: workspace)
        guard let first = shared.first else {
            return nil
        }
        if shared.count == 1, first.key.lowercased() == path.lowercased() {
            return (ICloudSyncModel.stopSharingMessage(note: path, audience: first.value),
                    "Moving it to \(PlatformWords.trash) removes it for everyone it's shared with.")
        }
        let removes = shared.count == 1 ? "its shared note for everyone it's" : "its shared notes for everyone they're"
        return (ICloudSyncModel.stopSharingMessage(notes: shared.count, in: (path as NSString).lastPathComponent),
                "It and everything in it move to \(PlatformWords.trash), which removes \(removes) shared with.")
    }

    /// Shows the share sheet over the open note, saved first, at `anchor`.
    package func shareOpenFile(anchor: SharingAnchor? = nil) async {
        guard !isPreparingShare, let path = openFile, let url = document?.session?.url else {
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
        // As File's Export items: until a large note has parsed, there's nothing to export.
        var extras: [SharingExtra] = document?.session?.phase == .ready ? [.exportPDF, .exportHTML] : []
        if PlatformWords.sharesPrint, !extras.isEmpty {
            extras.append(.print)
        }
        switch services.iCloud.sharingAvailability(ofNoteAt: path, in: workspace) {
        case .available:
            guard case .internal(let id) = workspace else {
                return
            }
            do {
                try await services.iCloud.registerShare(ofNoteAt: path, in: id, on: provider) {
                    await self.sharingDocuments()
                }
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
        services.system.showSharingPicker(provider, extras: extras, in: services.windows.window(of: self), anchor: anchor) { [weak self] extra in
            self?.chose(extra)
        }
    }

    /// The notes whose edits still aren't on disk after saving this workspace's, as a note is shared.
    func sharingDocuments() async -> SharingDocuments {
        await saveOpenNotes()
        return SharingDocuments(unsavedNotes: services.sessions.sessionsWithUnsavedChanges.map(\.url), rewrites: services.sessions.rewrites)
    }

    private func chose(_ extra: SharingExtra) {
        switch extra {
        case .unavailable(let reason):
            error = WorkspaceError("Can't Share with People", message: reason)
        case .exportPDF:
            Task { await exportPDF() }
        case .exportHTML:
            Task { await exportHTML() }
        case .print:
            Task { await printDocument() }
        }
    }
}
