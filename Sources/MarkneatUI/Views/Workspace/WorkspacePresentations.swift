import MarkneatKit
import SwiftUI

/// A workspace window's sheets, confirmations, and alerts.
package struct WorkspacePresentations: ViewModifier {
    @Bindable var model: WorkspaceWindowModel
    /// False where the sidebar's rows ask it themselves: from here, an iPhone's popover points at the whole screen.
    let asksAboutTrash: Bool

    package init(model: WorkspaceWindowModel, asksAboutTrash: Bool = true) {
        self.model = model
        self.asksAboutTrash = asksAboutTrash
    }

    package func body(content: Content) -> some View {
        content
            .sheet(item: $model.sheet, onDismiss: model.sheetClosed) { sheet in
                WorkspaceSheetContent(sheet: sheet, model: model)
            }
            .confirmationDialog(
                confirmationTitle,
                isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
                // iPhone hides the title otherwise, and with it the name of what's asked about.
                titleVisibility: .visible,
                presenting: confirmation
            ) { confirmation in
                WorkspaceConfirmationActions(confirmation: confirmation, model: model)
            } message: { confirmation in
                Text(confirmationMessage(confirmation))
            }
            .sheet(isPresented: Binding(get: { model.showsExportProgress }, set: { if !$0 { model.cancelExport() } })) {
                PrintProgressSheet(model: model)
            }
            // Dismissed only by its Cancel: one closing as its move ends mustn't cancel the next, still to show.
            .sheet(isPresented: Binding(
                get: { model.showsFolderTransfer },
                set: { if !$0, model.folderTransfer != nil { model.cancelFolderTransfer() } }
            )) {
                FolderTransferSheet(model: model)
            }
            // Dismissed only by its Cancel: one closing as its import ends mustn't cancel the next, still to show.
            .sheet(isPresented: Binding(get: { model.imageImport != nil }, set: { if !$0, model.imageImport != nil { model.cancelImageImport() } })) {
                ImageImportSheet(model: model)
            }
            .alert(
                model.error?.title ?? "",
                isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } }),
                presenting: model.error
            ) { _ in
                Button("OK") {}
            } message: { error in
                Text(error.message)
            }
    }

    private var confirmation: WorkspaceConfirmation? {
        if case .moveToTrash = model.confirmation, !asksAboutTrash {
            return nil
        }
        return model.confirmation
    }

    private var confirmationTitle: String {
        switch confirmation {
        case .deleteICloudWorkspace(let id):
            "Delete “\(model.iCloudWorkspaces.first { $0.id == id }?.name ?? "")”?"
        case .discardUnsavedEdits(let file, _, _):
            "“\((file as NSString).lastPathComponent)” Couldn't Be Saved"
        case .moveToTrash(let path):
            model.trashQuestion(path).title
        case .openLink(let url):
            "Open “\(url.absoluteString)”?"
        case .lockNote(let path, _):
            "Lock “\((path as NSString).lastPathComponent)”?"
        case .shareLockedNote:
            "Share a Locked Note?"
        case nil:
            ""
        }
    }

    private func confirmationMessage(_ confirmation: WorkspaceConfirmation) -> String {
        switch confirmation {
        case .deleteICloudWorkspace(let id):
            model.deleteWorkspaceMessage(id)
        case .discardUnsavedEdits:
            model.unsavedReason
        case .moveToTrash(let path):
            model.trashQuestion(path).message
        case .openLink:
            "This link opens another app."
        case .lockNote(let path, let readableImages):
            model.lockQuestion(path, readableImages: readableImages)
        case .shareLockedNote:
            "People need your notes password to open it, and that password opens all your locked notes."
        }
    }
}

private struct WorkspaceSheetContent: View {
    let sheet: WorkspaceSheet
    let model: WorkspaceWindowModel

    var body: some View {
        switch sheet {
        case .newICloudWorkspace:
            WorkspaceNameSheet(renaming: nil, model: model)
        case .renameICloudWorkspace(let id):
            WorkspaceNameSheet(renaming: id, model: model)
        case .setNotesPassword:
            NotesPasswordSheet(form: model.newNotesPassword())
        case .unlockNotes(let request):
            NotesUnlockSheet(request: request, model: model)
        }
    }
}

private struct WorkspaceConfirmationActions: View {
    let confirmation: WorkspaceConfirmation
    let model: WorkspaceWindowModel

    var body: some View {
        switch confirmation {
        case .deleteICloudWorkspace(let id):
            Button("Delete", role: .destructive) { Task { await model.deleteICloudWorkspace(id) } }
        case .discardUnsavedEdits(_, let next, let trashing):
            Button("Discard Changes", role: .destructive) {
                Task { await model.discardUnsavedEdits(then: next, trashing: trashing) }
            }
        case .moveToTrash(let path):
            Button(model.trashQuestion(path).action, role: .destructive) {
                Task { await model.moveToTrash(path) }
            }
        case .openLink(let url):
            Button("Open") { model.confirmOpenLink(url) }
        case .lockNote(let path, _):
            Button("Lock") { Task { await model.lockNote(path) } }
        case .shareLockedNote:
            Button("Share…") { Task { await model.confirmShareLockedNote() } }
        }
        Button("Cancel", role: .cancel) { model.cancelConfirmation() }
    }
}
