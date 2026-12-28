@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Synchronization
import Testing

@testable import Markneat
@testable import MarkneatEditor
import MarkneatEditorCore

/// Workspace windows: the sidebar and its footer, the source editor, and what stands in for a file.
extension SnapshotTests {
    /// A folder workspace's sidebar and footer, with a folder open and a file Show All Files would show left out. Shown
    /// on its own: a `NavigationSplitView`'s sidebar column renders its rows' text in the wrong appearance offscreen.
    @Test
    @MainActor
    func sidebarWithFilesAndFolders() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 300))
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func sidebarRenamingANote() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let note = try #require(notes.window.children(of: "").first { $0.kind == .markdown })
        notes.window.beginRename(note.relativePath)

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 300))
        await notes.window.deactivate()
    }

    /// A row whose summary the model is writing shows a placeholder; the rest show their excerpts.
    @Test
    @MainActor
    func sidebarLoadingSummaries() async throws {
        let model = HeldSummarizer()
        let notes = try await FieldNotes(summarizer: model)
        defer { notes.cleanUp() }
        let watches = notes.window.watchSummaries()
        let summaries = notes.window.children(of: "").compactMap { notes.window.summary(for: $0) }
        await model.waitForRun()
        try await waitUntil { summaries.allSatisfy { $0.state != .pending } }
        #expect(summaries.contains { $0.state == .loading })

        assertBothAppearances(
            SidebarView(model: notes.window).environment(\.sidebarSummaryPulses, false),
            size: CGSize(width: 260, height: 300)
        )
        model.releaseAll()
        watches.forEach { $0.end() }
        await notes.window.deactivate()
    }

    /// A row on screen reads its own summary, with nothing else asking.
    @Test
    @MainActor
    func sidebarRowsReadTheirSummaries() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Plans\n\nPack light. Then go.\n".utf8).write(to: notes.appendingPathComponent("Plans.md"))
        let window = await app.window(.internal(.notes))
        let node = try #require(window.children(of: "").first { $0.name == "Plans.md" })
        // The row is handed this same summary while it's held.
        let summary = try #require(window.summary(for: node))
        #expect(summary.state == .pending)

        let host = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 260, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = NSHostingView(rootView: SidebarView(model: window).frame(width: 260, height: 300))
        host.layoutIfNeeded()
        host.displayIfNeeded()
        try await waitUntil { summary.state == .text("Pack light.") }
        host.close()
        await window.deactivate()
    }

    /// Mid-drag, started at a pointer since a snapshot can't move a mouse: the dragged file fades, and a border wraps the
    /// open folder it would go into and that folder's contents.
    @Test
    @MainActor
    func sidebarDraggingIntoAFolder() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let system = SidebarDragSystem(
            sleep: { _ in }, isEscapePressed: { false }, isPointerDown: { true }, isOptionPressed: { false }, isControlPressed: { false }
        )
        // One drag per appearance: the sidebar tears its drag down as it goes, when the light capture's window closes.
        func drag() -> SidebarDragController {
            let drag = SidebarDragController(model: notes.window, system: system, initialDrag: ("Reading List.md", CGPoint(x: 130, y: 74)))
            drag.reducesMotion = true
            return drag
        }

        assertBothAppearances(SidebarView(model: notes.window, drag: drag()), size: CGSize(width: 260, height: 300))
        await notes.window.deactivate()
    }

    /// Source mode, colored.
    @Test
    @MainActor
    func sourceEditor() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let window = notes.window
        window.showsSource = true
        await window.open("Ideas.md")
        try await waitUntil { window.document?.isTextLoaded == true }

        assertBothAppearances(DocumentPane(model: window), size: CGSize(width: 680, height: 330))
        await window.deactivate()
    }

    /// The rendered view: spacing between kinds of blocks, inline styles, list markers, and a quote's bar.
    @Test
    @MainActor
    func renderedDocument() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let window = notes.window
        window.showsSource = false
        await window.open("Styles.md")
        try await waitUntil { window.document?.session?.phase == .ready }

        assertBothAppearances(DocumentPane(model: window), size: CGSize(width: 680, height: 720))
        await window.deactivate()
    }

    @Test
    @MainActor
    func emptyWorkspace() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.removeItem(at: notes.appendingPathComponent("Welcome.md"))
        let window = await app.window(.internal(.notes))

        assertBothAppearances(
            HStack(spacing: 0) {
                SidebarView(model: window)
                    .frame(width: 260)
                Divider()
                DocumentPane(model: window)
            },
            size: CGSize(width: 760, height: 400)
        )
        await window.deactivate()
    }

    @Test
    @MainActor
    func documentBanners() {
        assertBothAppearances(
            VStack(spacing: 0) {
                DocumentBanner(
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .orange,
                    message: "This file changed on disk while you were editing it."
                ) {
                    Button("Keep My Version") {}
                    Button("Use Version on Disk") {}
                }
                DocumentBanner(systemImage: "trash", tint: .red, message: "This file was deleted or moved to the Trash.") {
                    Button("Restore") {}
                    Button("Close") {}
                }
                DocumentBanner(systemImage: "exclamationmark.triangle", tint: .red, message: "Couldn't save: The disk is full.") {
                    Button("Try Again") {}
                }
                DocumentBanner(
                    systemImage: "exclamationmark.triangle",
                    tint: .red,
                    message: DocumentBanners.message(forUnsavedVersion: "The disk is full.")
                ) {
                    Button("Try Again") {}
                }
                DocumentBanner(systemImage: "doc.on.doc", tint: .orange, message: DocumentBanners.message(forCopies: 1)) {
                    Button("Show Copy") {}
                    Button("Dismiss") {}
                }
                DocumentBanner(systemImage: "lock", tint: .secondary, message: "Read-only: you don't have permission to change this file.") {
                    EmptyView()
                }
            },
            size: CGSize(width: 720, height: 270)
        )
    }

    @Test
    @MainActor
    func fileOpenInAnotherWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let first = await app.window(.internal(.notes))
        await first.open("Welcome.md")
        let second = await app.window(.folder(at: notes))
        await second.open("Welcome.md")

        assertBothAppearances(DocumentPane(model: second), size: CGSize(width: 480, height: 280))
        await first.deactivate()
        await second.deactivate()
    }

    @Test
    @MainActor
    func fileThatCantBeRead() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: notes.appendingPathComponent("Welcome.md").path)
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        try await waitUntil { window.document?.session?.phase != .loading }

        assertBothAppearances(DocumentPane(model: window), size: CGSize(width: 480, height: 280))
        await window.deactivate()
    }

    @Test
    @MainActor
    func newICloudWorkspaceSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)

        assertBothAppearances(WorkspaceNameSheet(renaming: nil, model: window), size: CGSize(width: 360, height: 170))
    }

    /// A sidebar move that's taken a while, which Cancel stops, after an import; ended, as its sheet slides away, still
    /// saying what it was and how far it got.
    @Test
    @MainActor
    func moveProgressSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)
        window.folderTransfer = FolderTransferProgress(direction: .importing, name: "Old", fraction: 0.9)
        window.folderTransfer = nil
        window.folderTransfer = FolderTransferProgress(direction: .moving, name: "Trips")
        window.folderTransfer?.fraction = 0.4
        window.folderTransfer = nil

        assertBothAppearances(FolderTransferSheet(model: window), size: CGSize(width: 320, height: 110))
    }

    /// A print laying itself out, after another; done, as its sheet slides away, still showing how far it got.
    @Test
    @MainActor
    func printProgressSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)
        window.exportProgress = 0.9
        window.exportProgress = nil
        window.exportProgress = 0.2
        window.exportProgress = 0.6
        window.exportProgress = nil

        assertBothAppearances(PrintProgressSheet(model: window), size: CGSize(width: 320, height: 110))
    }

    /// One image coming in, after two did; in, as its sheet slides away, still saying it's one and how far it got.
    @Test
    @MainActor
    func imageImportSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)
        window.imageImport = ImageImportProgress(count: 2)
        window.imageImport = nil
        let image = ImageImportProgress(count: 1)
        window.imageImport = image
        image.copy.expect(10)
        image.copy.advance(by: 4)
        image.finish()
        window.imageImport = nil

        assertBothAppearances(ImageImportSheet(model: window), size: CGSize(width: 320, height: 110))
    }

    /// A sidebar move's links following it, which Cancel can't stop halfway.
    @Test
    @MainActor
    func linksFollowingSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)
        window.folderTransfer = FolderTransferProgress(direction: .moving, name: "Trips", fraction: 0.7, isCancellable: false, isFollowingLinks: true)

        assertBothAppearances(FolderTransferSheet(model: window), size: CGSize(width: 320, height: 110))
    }
}

/// A folder workspace named "Field Notes" with a folder, two Markdown files, and a text file, spelling off so no
/// squiggle lands in a baseline, and the sidebar's summaries read.
@MainActor
struct FieldNotes {
    static let ideas = """
    # Ideas

    Things worth **trying** this year, in *no* particular order:

    - [x] Learn to bake `sourdough`
    - [ ] Read [The Overstory](https://example.com/overstory)
    1. Walk the coast

    > Start small, then keep going.

    ```swift
    let year = 2026
    ```

    """

    static let styles = """
    # Field notes

    A paragraph with **bold**, *italic*, ***both***, `inline code`, ~~struck~~ text, and a \\
    [link](https://example.com), wrapping onto a second line at this width.

    ## Lists

    - A bullet
      - Nested inside it
    - [x] A finished task
    - [ ] One still to do

    1. First
    2. Second

    > A quote's bar runs down
    >
    > through both of its paragraphs.

    ### Code

    ```swift
    let notes = ["field", "garden"]
    ```

    | Kind | Count |
    | --- | ---: |
    | Notes | 12 |

    """

    let app: TestApp
    let folder: TemporaryFolder
    let window: WorkspaceWindowModel

    /// With `summarizer`, the rows' summaries are left for the test to read. `tagged` tags three notes, one with more
    /// than fit beside each other.
    init(summarizer: (any DocumentSummarizer)? = nil, tagged: Bool = false) async throws {
        app = TestApp(summarizer: summarizer ?? UnavailableSummarizer())
        folder = try TemporaryFolder()
        let root = try folder.folder("Field Notes")
        let ideasTags = tagged ? "---\ntags: [ideas, someday, baking, travel, reading]\n---\n\n" : ""
        try folder.write(ideasTags + Self.ideas, to: "Field Notes/Ideas.md")
        try folder.write(Self.styles, to: "Field Notes/Styles.md")
        try folder.write((tagged ? "---\ntags: [books]\n---\n\n" : "") + "# Reading\n", to: "Field Notes/Reading List.md")
        try folder.write((tagged ? "---\ntags: [travel]\n---\n\n" : "") + "# 2026\n", to: "Field Notes/Journal/2026.md")
        try folder.write("not Markdown", to: "Field Notes/cover.txt")
        app.services.settings.update { $0.checksSpelling = false }
        app.services.workspaceState.update(.folder(at: root)) { $0.expandedFolders = ["Journal"] }
        window = await app.window(.folder(at: root))
        if summarizer == nil {
            await window.readSummaries()
        }
        if tagged {
            _ = await window.fileIndexSettled()
            await window.tagIndex?.settled()
        }
    }

    func cleanUp() {
        app.cleanUp()
        folder.cleanUp()
    }
}

/// A model whose runs wait until `releaseAll()`, suspended rather than holding a thread.
final class HeldSummarizer: DocumentSummarizer {
    private struct State {
        var runs = 0
        var held: [CheckedContinuation<SummaryOutcome, Never>] = []
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    var inputLimit: Int {
        4_000
    }

    var isAvailable: Bool {
        true
    }

    var version: Int {
        1
    }

    func summarize(_ text: String) async -> SummaryOutcome {
        await withCheckedContinuation { continuation in
            let waiter = state.withLock { state in
                state.runs += 1
                state.held.append(continuation)
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume()
        }
    }

    /// Returns once a run has started.
    func waitForRun() async {
        await withCheckedContinuation { continuation in
            let hasRun = state.withLock { state in
                if state.runs == 0 {
                    state.waiter = continuation
                }
                return state.runs > 0
            }
            if hasRun {
                continuation.resume()
            }
        }
    }

    func releaseAll() {
        let held = state.withLock { state in
            defer { state.held = [] }
            return state.held
        }
        held.forEach { $0.resume(returning: .declined) }
    }
}
