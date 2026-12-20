import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// A note, read: its blocks, an outline to jump through, and links that open notes or the web.
struct NoteScreen: View {
    let browser: WorkspaceBrowser
    let path: String
    let openNote: (String) -> Void
    /// The system's: this screen sets its own `openURL` below itself.
    @Environment(\.openURL) private var openWeb
    @State private var note: NoteEditor?
    /// The `path` `note` was opened for, as a request replacing the navigation may hand this view another.
    @State private var opened: String?
    @State private var isShown = false
    @State private var couldntOpen = false
    @State private var showsOutline = false
    @State private var jump: Int?

    var body: some View {
        content
            .navigationTitle(NoteRowContent.title(of: ((note?.path ?? path) as NSString).lastPathComponent))
            .toolbar {
                if let note, note.headings.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Outline", systemImage: "list.bullet.indent") { showsOutline = true }
                    }
                }
            }
            .sheet(isPresented: $showsOutline) {
                OutlineSheet(headings: note?.headings ?? []) { heading in
                    jump = note?.reading?.block(showing: heading.leaf)?.id
                    showsOutline = false
                }
            }
            .environment(\.openURL, OpenURLAction { url in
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
        }
        note = browser.open(path)
        opened = path
        couldntOpen = note == nil
    }

    @ViewBuilder
    private var content: some View {
        if note?.isGone == true {
            message("This note is gone.")
        } else if couldntOpen {
            message("This note can't be opened.")
        } else if note?.isDeleted == true {
            message("This note was deleted.")
        } else if let failure = note?.failure {
            message(failure == .binary ? "This file isn't text." : "This note can't be read.")
        } else if let note, let reading = note.reading {
            if reading.blocks.isEmpty {
                message("This note is empty.")
            } else {
                NoteBlocks(
                    note: note,
                    reading: reading,
                    jump: $jump,
                    follow: follow,
                    allowRemoteImages: { browser.allowRemoteImages(in: note) }
                )
            }
        } else {
            ProgressView()
        }
    }

    private func message(_ text: LocalizedStringKey) -> some View {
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
    let follow: (String) -> Void
    let allowRemoteImages: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if note.hasRemoteImages, !note.allowsRemoteImages {
                        Button("Load Remote Images", systemImage: "photo", action: allowRemoteImages)
                    }
                    ForEach(reading.blocks) { block in
                        BlockRow(block: block, note: note, follow: follow)
                    }
                }
                .scenePadding(.horizontal)
            }
            .onChange(of: jump) {
                if let jump {
                    proxy.scrollTo(jump, anchor: .top)
                    self.jump = nil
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
