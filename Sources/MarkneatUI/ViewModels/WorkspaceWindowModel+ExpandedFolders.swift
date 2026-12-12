import Foundation

/// The sidebar's folders that show their contents, which each workspace keeps (`WorkspaceViewState.expandedFolders`),
/// listed as they open.
extension WorkspaceWindowModel {
    package func isExpanded(_ folder: String) -> Bool {
        expandedFolders.contains(folder)
    }

    package func setExpanded(_ isExpanded: Bool, folder: String) {
        if isExpanded {
            expandedFolders.insert(folder)
        } else {
            expandedFolders.remove(folder)
        }
        persistExpandedFolders()
        if isExpanded {
            Task { await load(folder) }
        }
    }

    func persistExpandedFolders() {
        let expanded = expandedFolders
        services.workspaceState.update(workspace) { $0.expandedFolders = expanded }
    }

    /// Lists the root and every expanded folder not listed yet, parents first.
    func loadTree() async {
        await load("")
        for folder in expandedFolders.sorted() where tree?.isLoaded(folder) == false {
            await load(folder)
        }
    }
}
