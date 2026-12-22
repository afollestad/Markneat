import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// A note: its blocks, an outline, links to notes and the web, and light edits.
struct NoteScreen: View {
    let browser: WorkspaceBrowser
    let path: String
    let openNote: (String) -> Void
    /// The system's: this screen sets its own `openURL` below itself.
    @Environment(\.openURL) private var openWeb
    @Environment(\.scenePhase) private var phase
    @State private var note: NoteEditor?
    /// The `path` `note` was opened for, as a request replacing the navigation may hand this view another.
    @State private var opened: String?
    @State private var isShown = false
    @State private var couldntOpen = false
    @State private var showsOutline = false
    @State private var jump: Int?
    /// Edit mode as chosen, which holds while the note can't take edits for a moment (`editing`).
    @State private var isEditing = false
    @State private var edited: EditedBlock?
    @State private var isAdding = false

    var body: some View {
        content
            .navigationTitle(NoteRowContent.title(of: ((note?.path ?? path) as NSString).lastPathComponent))
            .toolbar {
                if let note, note.headings.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Outline", systemImage: "list.bullet.indent") { showsOutline = true }
                    }
                }
                if let note, note.isEditable, case .reading = shown {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Add", systemImage: "plus") { isAdding = true }
                        Spacer()
                        Button(isEditing ? "Done" : "Edit", systemImage: isEditing ? "checkmark" : "pencil") { isEditing.toggle() }
                    }
                }
            }
            .sheet(item: $edited) { edited in
                EditBlockSheet(browser: browser, edited: edited, note: note) { text in
                    note?.replace(edited.block, from: edited.markdown, withMarkdown: text) == true
                        ? nil : refusal(otherwise: "The note changed meanwhile, so this couldn't be saved.")
                }
            }
            .sheet(isPresented: $isAdding) {
                AddSheet(browser: browser, note: note) { text, addition in
                    note?.append(text, as: addition) == true ? nil : refusal(otherwise: "This note can't change now.")
                }
            }
            .sheet(isPresented: $showsOutline) {
                OutlineSheet(headings: note.flatMap { $0.isHidden(in: phase) ? nil : $0.headings } ?? []) { heading in
                    jump = note?.reading?.block(showing: heading.leaf)?.id
                    showsOutline = false
                }
            }
            .onChange(of: note?.isLocked == true) { showsOutline = false }
            .environment(\.openURL, OpenURLAction { url in
                guard !editing else {
                    return .discarded
                }
                switch link(NoteReading.destination(of: url)) {
                case .note(let linked):
                    openNote(linked)
                    return .handled
                case .web(let web):
                    return .systemAction(web)
                case nil:
                    return .discarded
                }
            })
            .task(id: path) {
                isShown = true
                show()
            }
            // A back swipe let go shows the screen below (taking the browser's note) and hides it again.
            .onChange(of: browser.note == nil) {
                if isShown, browser.note == nil {
                    show()
                }
            }
            .onDisappear {
                isShown = false
                if let note {
                    browser.close(note)
                }
            }
    }

    /// Again each time it shows, as the note shown above it took its place in the browser.
    private func show() {
        if let note, opened == path {
            couldntOpen = !browser.reopen(note)
            return
        }
        if let note {
            browser.close(note)
            (isEditing, edited, isAdding) = (false, nil, false)
        }
        note = browser.open(path)
        opened = path
        couldntOpen = note == nil
    }

    private var editing: Bool {
        isEditing && note?.isEditable == true
    }

    private var shown: Shown {
        if note?.isGone == true {
            .message("This note is gone.")
        } else if couldntOpen {
            .message("This note can't be opened.")
        } else if note?.isDeleted == true {
            .message("This note was deleted.")
        } else if let note, note.isHidden(in: phase) {
            .locked(note)
        } else if let failure = note?.failure {
            .message(failure == .binary ? "This file isn't text." : "This note can't be read.")
        } else if let note, let reading = note.reading {
            .reading(note, reading)
        } else {
            .loading
        }
    }

    private func refusal(otherwise: String) -> String {
        if let lock = note?.shareLock {
            return lock.message()
        }
        if note?.hasConflict == true {
            return ConflictChoice.message
        }
        if case .message(let text) = shown {
            return text
        }
        return otherwise
    }

    @ViewBuilder
    private var content: some View {
        switch shown {
        case .message(let text):
            message(text)
        case .locked(let note):
            NoteGate(browser: browser, note: note)
        case .reading(let note, let reading):
            NoteBlocks(
                note: note,
                reading: reading,
                jump: $jump,
                isEditing: editing,
                follow: follow,
                edit: { block in
                    edited = note.markdown(of: block).map { EditedBlock(block: block, markdown: $0) }
                },
                allowRemoteImages: { browser.allowRemoteImages(in: note) }
            )
        case .loading:
            ProgressView()
        }
    }

    private func message(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .scenePadding(.horizontal)
        }
    }

    private func link(_ destination: String) -> NoteLink? {
        note.flatMap { browser.link(destination, in: $0) }
    }

    /// A linked image's tap, which no `openURL` carries.
    private func follow(_ destination: String) {
        guard !editing else {
            return
        }
        switch link(destination) {
        case .note(let linked):
            openNote(linked)
        case .web(let web):
            openWeb(web)
        case nil:
            break
        }
    }
}

private struct NoteBlocks: View {
    let note: NoteEditor
    let reading: NoteReading
    @Binding var jump: Int?
    let isEditing: Bool
    let follow: (String) -> Void
    let edit: (ReadingBlock) -> Void
    let allowRemoteImages: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if let lock = note.shareLock {
                        Label(lock.message(), systemImage: "lock")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if note.hasConflict {
                        VStack(alignment: .leading, spacing: 6) {
                            ConflictChoice(note: note)
                        }
                        .id(ObjectIdentifier(ConflictChoice.self))
                    }
                    if note.hasRemoteImages, !note.allowsRemoteImages {
                        Button("Load Remote Images", systemImage: "photo", action: allowRemoteImages)
                    }
                    if reading.blocks.isEmpty {
                        Text("This note is empty.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(reading.blocks) { block in
                        BlockRow(
                            block: block,
                            note: note,
                            follow: follow,
                            toggle: note.isEditable && block.leaf != nil ? { depth in note.toggleTask(in: block, at: depth) } : nil,
                            edit: isEditing && note.holdsEditableText(block) ? { edit(block) } : nil
                        )
                    }
                }
                .scenePadding(.horizontal)
            }
            .onScrollGeometryChange(for: CGFloat.self, of: \.contentOffset.y) { _, _ in note.used() }
            .onChange(of: jump) {
                if let jump {
                    proxy.scrollTo(jump, anchor: .top)
                    self.jump = nil
                }
            }
            // It comes of an edit, made where the screen scrolled to, far from the choice above.
            .onChange(of: note.hasConflict) {
                if note.hasConflict {
                    proxy.scrollTo(ObjectIdentifier(ConflictChoice.self), anchor: .top)
                    AccessibilityNotification.Announcement(ConflictChoice.message).post()
                }
            }
        }
    }
}

private struct OutlineSheet: View {
    let headings: [OutlineHeading]
    let pick: (OutlineHeading) -> Void

    var body: some View {
        List(headings) { heading in
            Button {
                pick(heading)
            } label: {
                Text(heading.title)
                    .lineLimit(2)
                    .padding(.leading, CGFloat(min(heading.level, 4) - 1) * 6)
            }
        }
        .navigationTitle("Outline")
    }
}

private enum Shown {
    /// Why the note's blocks don't show.
    case message(String)
    case locked(NoteEditor)
    case reading(NoteEditor, NoteReading)
    case loading
}
