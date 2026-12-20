import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// What a list asked to do with the workspace's items, from a row's swipe or the toolbar.
enum FileAction: Identifiable {
    /// In the folder named.
    case newNote(String)
    case newFolder(String)
    case rename(FileTreeNode)
    case delete(String)

    var id: String {
        switch self {
        case .newNote(let folder): "note:" + folder
        case .newFolder(let folder): "folder:" + folder
        case .rename(let node): "rename:" + node.relativePath
        case .delete(let path): "delete:" + path
        }
    }
}

extension View {
    /// Shows the sheet each `FileAction` asks for; `open` shows a note made.
    func fileActions(_ action: Binding<FileAction?>, browser: WorkspaceBrowser, open: @escaping (String) -> Void) -> some View {
        modifier(FileActionSheets(action: action, browser: browser, open: open))
    }
}

/// The sheets of `fileActions(_:browser:open:)`. A note made opens once its sheet is gone: a push under a sheet still up
/// may not land.
private struct FileActionSheets: ViewModifier {
    @Binding var action: FileAction?
    let browser: WorkspaceBrowser
    let open: (String) -> Void
    @State private var made: String?

    func body(content: Content) -> some View {
        content.sheet(item: $action) {
            if let made {
                self.made = nil
                open(made)
            }
        } content: { action in
            switch action {
            case .newNote(let folder):
                NewNoteSheet { text in
                    let outcome = await browser.newNote(text, in: folder)
                    if case .done(let path, _) = outcome {
                        made = path
                    }
                    return SheetResult(outcome)
                }
            case .newFolder(let folder):
                NameSheet(title: "New Folder", name: "") { SheetResult(await browser.newFolder(named: $0, in: folder)) }
            case .rename(let node):
                NameSheet(title: "Rename", name: node.kind == .folder ? node.name : NoteRowContent.title(of: node.name)) {
                    SheetResult(await browser.rename(node.relativePath, to: $0))
                }
            case .delete(let path):
                TrashSheet(question: browser.trashQuestion(path)) { SheetResult(await browser.moveToTrash(path)) }
            }
        }
    }
}

/// New Note and New Folder, for a list's bottom bar.
struct NewItemButtons: ToolbarContent {
    let folder: String
    let act: (FileAction) -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button("New Note", systemImage: "square.and.pencil") { act(.newNote(folder)) }
            Spacer()
            Button("New Folder", systemImage: "folder.badge.plus") { act(.newFolder(folder)) }
        }
    }
}

/// How a sheet's action ended: it goes once done, unless it has something to say first.
enum SheetResult {
    case done
    /// Nothing changed: the sheet stays, saying why.
    case refused(String)
    /// Done, but for what this says.
    case warned(String)

    init(_ outcome: FileOutcome) {
        switch outcome {
        case .done(_, let warning):
            self = warning.map { .warned($0.message) } ?? .done
        case .failed(let error):
            self = .refused(error.message)
        }
    }

    /// What the sheet says, posted as it's said: the sheet staying up says nothing by itself.
    var notice: String? {
        switch self {
        case .done: nil
        case .refused(let notice), .warned(let notice): notice
        }
    }
}

/// A name to type, saved by `save`.
struct NameSheet: View {
    let title: String
    @State var name: String
    let save: (String) async -> SheetResult
    @State private var result: SheetResult?
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let isWarned = if case .warned = result { true } else { false }
        List {
            TextField("Name", text: $name)
                .disabled(isWarned)
            if let notice = result?.notice {
                Text(notice)
                    .foregroundStyle(isWarned ? Color.secondary : .red)
            }
            if isWarned {
                Button("OK") { dismiss() }
            } else {
                Button("Save") {
                    Task {
                        isSaving = true
                        result = await save(name.trimmingCharacters(in: .whitespacesAndNewlines))
                        isSaving = false
                        result.flatMap(\.notice).map { AccessibilityNotification.Announcement($0).post() }
                        if case .done = result {
                            dismiss()
                        }
                    }
                }
                .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .navigationTitle(title)
        .interactiveDismissDisabled(isSaving)
        .onChange(of: name) { result = nil }
    }
}

/// A new note's text, from which it takes its name.
struct NewNoteSheet: View {
    let create: (String) async -> SheetResult
    @State private var text = ""
    @State private var refusal: String?
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let refusal {
                    Text(refusal)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                TextField("Text", text: $text, axis: .vertical)
            }
            .navigationTitle("New Note")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", systemImage: "checkmark") {
                        Task {
                            isSaving = true
                            let result = await create(text)
                            isSaving = false
                            refusal = result.notice
                            refusal.map { AccessibilityNotification.Announcement($0).post() }
                            if refusal == nil {
                                dismiss()
                            }
                        }
                    }
                    .disabled(isSaving || text.allSatisfy(\.isWhitespace))
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
    }
}

/// What deleting an item asks, as sync's questions do (`QuestionContent`), and the deletion once it's confirmed. Asked as
/// it was first: deleting changes what the browser would ask, while the sheet is still up.
struct TrashSheet: View {
    @State private var asked: WatchQuestion
    @State private var failed: WatchQuestion?
    let trash: () async -> SheetResult
    @State private var isTrashing = false
    @Environment(\.dismiss) private var dismiss

    init(question: TrashQuestion, trash: @escaping () async -> SheetResult) {
        let choices = [
            WatchQuestion.Choice(title: question.action, role: .destructive, answer: true),
            WatchQuestion.Choice(title: "Cancel", role: .cancel, answer: false)
        ]
        _asked = State(initialValue: WatchQuestion(message: question.title, detail: question.message, choices: choices) { _ in })
        self.trash = trash
    }

    var body: some View {
        ScrollView {
            QuestionContent(question: failed ?? asked) { confirmed in
                guard confirmed else {
                    dismiss()
                    return
                }
                Task {
                    isTrashing = true
                    let refusal = await trash().notice
                    isTrashing = false
                    guard let refusal else {
                        dismiss()
                        return
                    }
                    failed = WatchQuestion(message: asked.message, detail: refusal, choices: [.init(title: "OK", role: nil, answer: false)]) { _ in }
                    AccessibilityNotification.Announcement(refusal).post()
                }
            }
            .disabled(isTrashing)
        }
        .interactiveDismissDisabled(isTrashing)
        .toolbarVisibility(.hidden, for: .navigationBar)
    }
}
