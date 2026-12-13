import MarkneatUI
import SwiftUI

/// Share: the open note's share sheet (`WorkspaceWindowModel.shareOpenFile`).
struct ShareToolbarButton: ToolbarContent {
    let model: WorkspaceWindowModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                let anchor = SharingAnchor.clicked(by: NSApp.currentEvent)
                Task { await model.shareOpenFile(anchor: anchor) }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .help("Share")
            .accessibilityLabel("Share")
            .disabled(model.document?.session == nil || model.isPreparingShare)
        }
    }
}
