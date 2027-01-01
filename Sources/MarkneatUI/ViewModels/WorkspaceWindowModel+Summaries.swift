import MarkneatKit

/// The sidebar rows' one-line summaries and task counts (`DocumentSummaries`).
extension WorkspaceWindowModel {
    package func summary(for node: FileTreeNode) -> FileSummary? {
        services.summaries.summary(for: node)
    }

    package func watch(_ summary: FileSummary) async {
        await services.summaries.watch(summary)
    }

    func follow(_ document: OpenDocument) {
        followTags(of: document)
        followTasks(of: document)
        followLock(of: document)
        followShareLock(of: document)
        followVoiceOver(in: document)
        followDeletion(of: document)
    }

    func followTasks(of document: OpenDocument) {
        document.onTasksChange = { [weak self, weak document] tasks in
            guard let self, let document, self.document === document, let openFileRealPath else {
                return
            }
            services.summaries.setLiveTasks(tasks, for: openFileRealPath)
        }
    }

    /// Clears what the sidebar, its search included, shows and keeps of the open note's text as it's locked.
    func followLock(of document: OpenDocument) {
        document.onLock = { [weak self, weak document] wasPlain in
            guard let self, let document, self.document === document else {
                return
            }
            if let openFile {
                tagIndex?.notesLocked([openFile])
                // No search shows one that was locked all along.
                if wasPlain {
                    forgetSearchMatches(in: [openFile])
                }
            }
            if let openFileRealPath {
                services.summaries.noteLocked(at: openFileRealPath)
            }
        }
    }

    func openFileSummaryMoved(from old: String?) {
        if let old, let openFileRealPath {
            services.summaries.itemMoved(from: old, to: openFileRealPath)
        }
    }

    /// The open file's count is read from disk again, once its editor has let go of it, saved.
    func releaseOpenFileTasks() {
        if let openFileRealPath {
            services.summaries.setLiveTasks(nil, for: openFileRealPath)
        }
    }
}
