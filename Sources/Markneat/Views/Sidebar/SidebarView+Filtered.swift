import MarkneatKit
import MarkneatUI
import SwiftUI

/// The notes carrying every tag filtered by, flat, each with its folder.
struct SidebarFilteredFiles: View {
    let model: WorkspaceWindowModel

    var body: some View {
        ForEach(model.filteredFiles(pinned: false)) { node in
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
