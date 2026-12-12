import MarkneatKit
import MarkneatUI
import SwiftUI

/// The notes carrying every tag filtered by, flat, each with its folder.
struct SidebarFilteredFiles: View {
    let model: WorkspaceWindowModel

    var body: some View {
        ForEach(model.filteredFiles()) { node in
            SidebarFileRow(
                node: node,
                depth: 0,
                summary: model.summary(for: node),
                tags: model.tags(for: node),
                mark: model.sharedMark(for: node),
                folder: WorkspacePaths.parent(of: node.relativePath),
                model: model
            )
        }
    }
}

struct SidebarFilteredEmptyStates: View {
    let model: WorkspaceWindowModel

    var body: some View {
        if model.root == nil || model.rootUnreadable {
            SidebarEmptyStates(model: model)
        } else if model.filteredFiles().isEmpty {
            if model.tagIndex?.isComplete == true {
                EmptyState(
                    systemImage: "tag",
                    title: "No Matching Notes",
                    message: model.tagFilters.count == 1
                        ? "No note in this workspace is tagged “\(model.tagFilters[0])”."
                        : "No note in this workspace carries all of these tags."
                ) {
                    Button("Clear Filters") { model.clearTagFilters() }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Finding tags")
            }
        }
    }
}
