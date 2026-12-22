import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// A block's text, as Markdown, being edited.
struct EditedBlock: Identifiable {
    let block: ReadingBlock
    let markdown: String

    var id: Int { block.id }
}

/// Edits a block's text. `save` answers why it was refused, which the sheet says, keeping the text.
struct EditBlockSheet: View {
    let browser: WorkspaceBrowser
    let edited: EditedBlock
    let note: NoteEditor?
    let save: (String) -> String?
    @State private var text: String
    @State private var refusal: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(browser: WorkspaceBrowser, edited: EditedBlock, note: NoteEditor?, save: @escaping (String) -> String?) {
        self.browser = browser
        self.edited = edited
        self.note = note
        self.save = save
        _text = State(initialValue: edited.markdown)
    }

    var body: some View {
        let isShut = note?.isHidden(in: phase) == true
        NavigationStack {
            List {
                SheetNotice(note: note, refusal: refusal)
                TextField("Text", text: $text, axis: .vertical)
            }
            .onChange(of: note?.hasConflict == true) { refusal = nil }
            .navigationTitle(isShut ? "" : "Edit")
            .toolbar {
                if !isShut {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") {
                            refusal = save(text)
                            SheetNotice.announce(refusal)
                            if refusal == nil {
                                dismiss()
                            }
                        }
                    }
                }
            }
            .shut(isShut) {
                if let note {
                    NoteGate(browser: browser, note: note)
                }
            }
        }
        .onChange(of: text) { note?.used() }
    }
}

/// Adds text at the note's end. `add` answers why it was refused, as `EditBlockSheet`'s `save` does.
struct AddSheet: View {
    let browser: WorkspaceBrowser
    let note: NoteEditor?
    let add: (String, NoteEditor.Addition) -> String?
    @State private var text = ""
    @State private var addition = NoteEditor.Addition.paragraph
    @State private var refusal: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let isShut = note?.isHidden(in: phase) == true
        NavigationStack {
            List {
                SheetNotice(note: note, refusal: refusal)
                TextField("Text", text: $text, axis: .vertical)
                Picker("As", selection: $addition) {
                    Text("Paragraph").tag(NoteEditor.Addition.paragraph)
                    Text("Task").tag(NoteEditor.Addition.task)
                    Text("List Item").tag(NoteEditor.Addition.listItem)
                }
            }
            .onChange(of: note?.hasConflict == true) { refusal = nil }
            .navigationTitle(isShut ? "" : "Add")
            .toolbar {
                if !isShut {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add", systemImage: "checkmark") {
                            refusal = add(text, addition)
                            SheetNotice.announce(refusal)
                            if refusal == nil {
                                dismiss()
                            }
                        }
                        .disabled(text.allSatisfy(\.isWhitespace))
                    }
                }
            }
            .shut(isShut) {
                if let note {
                    NoteGate(browser: browser, note: note)
                }
            }
        }
        .onChange(of: text) { note?.used() }
    }
}

/// The Mac's conflict banner: the edits made here, or the change made elsewhere, whichever is kept. Its parts are
/// unstacked, so a `List` gives each a row: one row's tap runs every button in it.
struct ConflictChoice: View {
    static let message = "This note changed elsewhere while you were editing it."
    let note: NoteEditor

    var body: some View {
        Label(Self.message, systemImage: "arrow.triangle.2.circlepath")
            .font(.footnote)
        Button("Keep My Version") { Task { await note.keepMine() } }
        Button("Use the Other Version") { Task { await note.useTheirs() } }
    }
}

/// Above the text, which can fill the screen: a conflict's choice while one is held, as saves wait on it, else why the
/// last save was refused.
private struct SheetNotice: View {
    let note: NoteEditor?
    let refusal: String?

    var body: some View {
        if let note, note.hasConflict {
            ConflictChoice(note: note)
        } else if let refusal {
            Text(refusal)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// Each time, as the sheet staying up says nothing, and the notice shows the same words again.
    static func announce(_ refusal: String?) {
        if let refusal {
            AccessibilityNotification.Announcement(refusal).post()
        }
    }
}
