import SwiftUI

/// The sidebar's folders that show their contents, which each workspace keeps (`WorkspaceViewState.expandedFolders`),
/// listed as they open.
extension WorkspaceWindowModel {
    package func isExpanded(_ folder: String) -> Bool {
        expandedFolders.contains(folder)
    }

    /// Pass no `animation` where the caller goes on to select or scroll to rows, which would aim at rows still moving.
    package func setExpanded(_ isExpanded: Bool, folder: String, animation: Animation? = nil) {
        withAnimation(animation) {
            if isExpanded {
                expandedFolders.insert(folder)
            } else {
                expandedFolders.remove(folder)
            }
        }
        persistExpandedFolders()
        if isExpanded {
            Task { await load(folder, animation: animation) }
        }
    }

    func persistExpandedFolders() {
        let expanded = expandedFolders
        services.workspaceState.update(workspace) { $0.expandedFolders = expanded }
    }

    /// Lists the root and every expanded folder not listed yet, parents first, then the pinned notes' folders.
    func loadTree() async {
        await load("")
        for folder in expandedFolders.sorted() where tree?.isLoaded(folder) == false {
            await load(folder)
        }
        await loadPinnedFolders()
    }
}
