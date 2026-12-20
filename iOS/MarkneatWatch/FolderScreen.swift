import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// One folder's notes and folders.
struct FolderScreen: View {
    let browser: WorkspaceBrowser
    let folder: String
    /// Shows a note made here.
    let open: (String) -> Void
    @State private var action: FileAction?

    var body: some View {
        let state = state
        List {
            switch state {
            case .listed:
                ForEach(browser.items(in: folder)) { NodeRow(browser: browser, node: $0) { action = $0 } }
            case .gone:
                Text("This folder is gone.")
                    .foregroundStyle(.secondary)
            case .listing:
                ProgressView()
            }
        }
        .navigationTitle((folder as NSString).lastPathComponent)
        .toolbar {
            if state == .listed {
                NewItemButtons(folder: folder) { action = $0 }
            }
        }
        .fileActions($action, browser: browser, open: open)
        // Again whenever the folder drops out of the tree, as when the workspace is renamed, or comes back to its parent.
        .task(id: state) {
            if state == .listing {
                await browser.reveal(folder)
            }
        }
    }

    /// Gone only while the nearest listed folder above it lacks the way down, so a folder put back lists again.
    private var state: FolderState {
        if browser.isLoaded(folder) {
            return .listed
        }
        var (parent, child) = (WorkspacePaths.parent(of: folder), folder)
        while !browser.isLoaded(parent) {
            guard !parent.isEmpty else {
                return .listing
            }
            (parent, child) = (WorkspacePaths.parent(of: parent), parent)
        }
        return browser.items(in: parent).contains { $0.relativePath == child } ? .listing : .gone
    }
}

private enum FolderState {
    case listing
    case listed
    case gone
}
