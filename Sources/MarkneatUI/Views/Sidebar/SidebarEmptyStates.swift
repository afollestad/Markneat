import MarkneatKit
import SwiftUI

package struct SidebarEmptyStates: View {
    let model: WorkspaceWindowModel

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
        if model.root == nil {
            EmptyState(
                systemImage: "questionmark.folder",
                title: "Folder Not Found",
                message: "This workspace's folder was moved or deleted."
            ) {
                Button(MenuCommand.open.title) { Task { await model.chooseAndOpen() } }
            }
        } else if model.rootUnreadable {
            EmptyState(
                systemImage: "lock.trianglebadge.exclamationmark",
                title: "Can't Read This Folder",
                message: "Markneat may need permission to open it. Check Privacy & Security in System Settings."
            )
        } else if model.tree?.isLoaded("") == true, model.children(of: "").isEmpty {
            EmptyState(
                systemImage: "doc.text",
                title: "No Markdown Files",
                message: "Markdown files and folders in this workspace show here."
            ) {
                Button(MenuCommand.newFile.title) { Task { await model.newFile() } }
            }
        }
    }
}

package struct SidebarFilteredEmptyStates: View {
    let model: WorkspaceWindowModel

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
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
