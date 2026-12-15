import MarkneatKit
import SwiftUI

/// A print or PDF laying itself out, once that has taken a moment (a long document, slow web images), which can be stopped.
struct PrintProgressSheet: View {
    let model: WorkspaceWindowModel

    init(model: WorkspaceWindowModel) {
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Preparing Pages…")
                .font(.headline)
            ProgressView(value: model.shownExportProgress)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelExport() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .fittedSheet(width: 320)
        // Only Cancel ends it: an iPhone sheet otherwise swipes away, cancelling unasked or hiding work that goes on.
        .interactiveDismissDisabled()
    }
}

/// Images pasted, dropped, or inserted, copying beside the file, once that has taken a moment (a large file, one a
/// cloud provider has to download first), which can be stopped.
struct ImageImportSheet: View {
    let model: WorkspaceWindowModel

    init(model: WorkspaceWindowModel) {
        self.model = model
    }

    var body: some View {
        let progress = model.shownImageImport
        VStack(alignment: .leading, spacing: 12) {
            Text(progress?.count == 1 ? "Copying Image…" : "Copying Images…")
                .font(.headline)
            ProgressView(value: progress?.fraction ?? 0)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelImageImport() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .fittedSheet(width: 320)
        .interactiveDismissDisabled()
    }
}

/// A folder copying into a new iCloud workspace, or a workspace out to a folder, or a sidebar item moving or copying,
/// which can be stopped until a move or copy has gone too far to (its links following it).
struct FolderTransferSheet: View {
    let model: WorkspaceWindowModel

    init(model: WorkspaceWindowModel) {
        self.model = model
    }

    var body: some View {
        let transfer = model.shownFolderTransfer
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.title(of: transfer))
                .font(.headline)
            ProgressView(value: transfer?.fraction ?? 0)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelFolderTransfer() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(transfer?.isCancellable == false)
            }
        }
        .padding(20)
        .fittedSheet(width: 320)
        .interactiveDismissDisabled()
    }

    private static func title(of transfer: FolderTransferProgress?) -> String {
        let name = transfer?.name ?? ""
        return switch transfer?.direction {
        case .exporting: "Exporting “\(name)”…"
        case .moving: transfer?.isFollowingLinks == true ? "Updating Links to “\(name)”…" : "Moving “\(name)”…"
        case .copying: "Copying “\(name)”…"
        case .importing, nil: "Importing “\(name)”…"
        }
    }
}
