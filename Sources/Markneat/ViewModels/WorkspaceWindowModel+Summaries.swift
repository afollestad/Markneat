import MarkneatKit

/// The sidebar rows' one-line summaries (`DocumentSummaries`).
extension WorkspaceWindowModel {
    func summary(for node: FileTreeNode) -> FileSummary? {
        services.summaries.summary(for: node)
    }

    func watch(_ summary: FileSummary) async {
        await services.summaries.watch(summary)
    }
}
