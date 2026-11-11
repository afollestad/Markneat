import MarkneatKit
import SwiftUI

/// The root of a workspace window. A placeholder until the sidebar and editor arrive.
struct WorkspaceWindow: View {
    let workspace: WorkspaceRef

    var body: some View {
        ContentUnavailableView {
            Label("Markneat", systemImage: "number.square")
        } description: {
            Text("A native Markdown editor for macOS.")
        }
        .frame(minWidth: 640, minHeight: 420)
        .navigationTitle(title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }

    private var title: String {
        switch workspace {
        case .internal:
            "Notes"
        case .folder(_, let path):
            URL(fileURLWithPath: path).lastPathComponent
        }
    }
}
