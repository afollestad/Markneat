import MarkneatKit

/// The sidebar rows' one-line summaries and task counts (`DocumentSummaries`).
extension WorkspaceWindowModel {
    package func summary(for node: FileTreeNode) -> FileSummary? {
        services.summaries.summary(for: node)
    }

    package func watch(_ summary: FileSummary) async {
        await services.summaries.watch(summary)
    }

    func followTasks(of document: OpenDocument) {
        document.onTasksChange = { [weak self, weak document] tasks in
            guard let self, let document, self.document === document, let openFileRealPath else {
                return
            }
            services.summaries.setLiveTasks(tasks, for: openFileRealPath)
        }
    }

    func openFileTasksMoved(from old: String?) {
        if let old, let openFileRealPath {
            services.summaries.moveLiveTasks(from: old, to: openFileRealPath)
        }
    }

    /// The open file's count is read from disk again, once its editor has let go of it, saved.
    func releaseOpenFileTasks() {
        if let openFileRealPath {
            services.summaries.setLiveTasks(nil, for: openFileRealPath)
        }
    }
}
