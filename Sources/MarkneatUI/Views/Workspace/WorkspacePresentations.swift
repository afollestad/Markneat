import MarkneatKit
import SwiftUI

/// A workspace window's sheets, confirmations, and alerts.
package struct WorkspacePresentations: ViewModifier {
    @Bindable var model: WorkspaceWindowModel

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package func body(content: Content) -> some View {
        content
            .sheet(item: $model.sheet, onDismiss: model.sheetClosed) { sheet in
                WorkspaceSheetContent(sheet: sheet, model: model)
            }
            .windowQuestions(of: model)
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
            .onChange(of: model.error == nil, model.coverClosed)
    }
}

/// Asks the window's question (`WorkspaceWindowModel.confirmation`) from the view it's on, while `anchor` is what asked it.
package struct AnchoredQuestion: ViewModifier {
    let anchor: WorkspaceConfirmation.Anchor
    let model: WorkspaceWindowModel

    package init(_ anchor: WorkspaceConfirmation.Anchor, model: WorkspaceWindowModel) {
        self.anchor = anchor
        self.model = model
    }

    package func body(content: Content) -> some View {
        content.questionDialog(WorkspaceQuestion(model: model, anchor: anchor))
    }
}

/// The window's question as one view asks it.
private struct WorkspaceQuestion {
    let model: WorkspaceWindowModel
    /// The only questions it asks; `nil` asks them all.
    let anchor: WorkspaceConfirmation.Anchor?

    var confirmation: WorkspaceConfirmation? {
        model.confirmation.flatMap { anchor == nil || $0.anchor == anchor ? $0 : nil }
    }

    /// Clears only its own question: one closing as its answer asks another mustn't take that one with it.
    var isAsked: Binding<Bool> {
        Binding { confirmation != nil } set: { if !$0, confirmation != nil { model.confirmation = nil } }
    }

    var title: String {
        switch confirmation {
        case .deleteICloudWorkspace(let id):
            "Delete “\(model.iCloudWorkspaces.first { $0.id == id }?.name ?? "")”?"
        case .discardUnsavedEdits(let file, _, _):
            "“\((file as NSString).lastPathComponent)” Couldn't Be Saved"
        case .moveToTrash(let path):
            model.trashQuestion(path).title
        case .deleteForGood(let path, let withImages):
            model.deletionQuestion(path, withImages: withImages).title
        case .undoForGood(let name, _):
            "Undo \(name)?"
        case .openLink(let url):
            "Open “\(url.absoluteString)”?"
        case .lockNote(let path, _, _):
            "Lock “\((path as NSString).lastPathComponent)”?"
        case .shareLockedNote:
            "Share a Locked Note?"
        case .resumeSketch:
            "Keep Drawing Your Sketch?"
        case nil:
            ""
        }
    }

    func message(_ confirmation: WorkspaceConfirmation) -> Text {
        switch confirmation {
        case .deleteICloudWorkspace(let id):
            Text(model.deleteWorkspaceMessage(id))
        case .discardUnsavedEdits:
            Text(model.unsavedReason)
        case .moveToTrash(let path):
            Text(model.trashQuestion(path).message)
        case .deleteForGood(let path, let withImages):
            Text(model.deletionQuestion(path, withImages: withImages).message)
        case .undoForGood:
            Text("There's no Trash where the copy is stored, so undoing deletes it for good. Originals stay where they are.")
        case .openLink:
            Text("This link opens another app.")
        case .lockNote(let path, let readableImages, _):
            Text(model.lockQuestion(path, readableImages: readableImages))
        case .shareLockedNote:
            Text("People need your notes password to open it, and that password opens all your locked notes.")
        case .resumeSketch(let path):
            Text("You were drawing in “\(((path as NSString).lastPathComponent as NSString).deletingPathExtension)” when Markneat closed.")
        }
    }

    func actions(_ confirmation: WorkspaceConfirmation) -> some View {
        WorkspaceConfirmationActions(confirmation: confirmation, model: model)
    }
}

extension View {
    /// The questions no `AnchoredQuestion` asks.
    @ViewBuilder
    fileprivate func windowQuestions(of model: WorkspaceWindowModel) -> some View {
        if PlatformWords.pointsQuestions {
            // Not a dialog, which would point at the middle of the screen.
            let question = WorkspaceQuestion(model: model, anchor: .window)
            alert(
                question.title, isPresented: question.isAsked, presenting: question.confirmation,
                actions: question.actions, message: question.message
            )
        } else {
            questionDialog(WorkspaceQuestion(model: model, anchor: nil))
        }
    }

    fileprivate func questionDialog(_ question: WorkspaceQuestion) -> some View {
        confirmationDialog(
            question.title,
            isPresented: question.isAsked,
            // iPhone hides the title otherwise, and with it the name of what's asked about.
            titleVisibility: .visible,
            presenting: question.confirmation,
            actions: question.actions,
            message: question.message
        )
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
        case .deleteForGood(let path, let withImages):
            Button(model.deletionQuestion(path, withImages: withImages).action, role: .destructive) {
                Task { await model.deleteForGood(path) }
            }
        case .undoForGood(let name, let registered):
            Button("Delete", role: .destructive) { model.undoForGood(name, registered: registered) }
        case .openLink(let url):
            Button("Open") { model.confirmOpenLink(url) }
        case .lockNote(let path, let readableImages, _):
            Button("Lock") { Task { await model.lockNote(path, readableImages: readableImages) } }
        case .shareLockedNote:
            Button("Share…") { Task { await model.confirmShareLockedNote() } }
        case .resumeSketch:
            Button("Keep Drawing") { model.resumeSketch() }
            Button("Discard Sketch", role: .destructive) { model.discardSketch() }
        }
        Button("Cancel", role: .cancel) { model.cancelConfirmation() }
    }
}
