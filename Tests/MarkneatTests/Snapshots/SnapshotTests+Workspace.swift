import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat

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

    /// Mid-drag, started at a pointer since a snapshot can't move a mouse: the dragged file fades, and a border wraps the
    /// open folder it would go into and that folder's contents.
    @Test
    @MainActor
    func sidebarDraggingIntoAFolder() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let system = SidebarDragSystem(sleep: { _ in }, isEscapePressed: { false }, isPointerDown: { true }, isOptionPressed: { false })
        let drag = SidebarDragController(model: notes.window, system: system, initialDrag: ("Reading List.md", CGPoint(x: 130, y: 30)))
        drag.reducesMotion = true

        assertBothAppearances(SidebarView(model: notes.window, drag: drag), size: CGSize(width: 260, height: 300))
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
                    Button("Retry") {}
                }
                DocumentBanner(systemImage: "lock", tint: .secondary, message: "Read-only: you don't have permission to change this file.") {
                    EmptyView()
                }
            },
            size: CGSize(width: 720, height: 180)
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
    func newICloudWorkspaceSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services)

        assertBothAppearances(WorkspaceNameSheet(sheet: .newICloudWorkspace, model: window), size: CGSize(width: 360, height: 170))
    }

    /// A sidebar move that's taken a while, which Cancel stops.
    @Test
    @MainActor
    func moveProgressSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services)
        window.folderTransfer = FolderTransferProgress(direction: .moving, name: "Trips", fraction: 0.4)

        assertBothAppearances(FolderTransferSheet(model: window), size: CGSize(width: 320, height: 110))
    }

    /// A sidebar move's links following it, which Cancel can't stop halfway.
    @Test
    @MainActor
    func linksFollowingSheet() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services)
        window.folderTransfer = FolderTransferProgress(direction: .moving, name: "Trips", fraction: 0.7, isCancellable: false, isFollowingLinks: true)

        assertBothAppearances(FolderTransferSheet(model: window), size: CGSize(width: 320, height: 110))
    }
}

/// A folder workspace named "Field Notes" with a folder, two Markdown files, and a text file, spelling off so no
/// squiggle lands in a baseline.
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

    let app = TestApp()
    let folder: TemporaryFolder
    let window: WorkspaceWindowModel

    init() async throws {
        folder = try TemporaryFolder()
        let root = try folder.folder("Field Notes")
        try folder.write(Self.ideas, to: "Field Notes/Ideas.md")
        try folder.write(Self.styles, to: "Field Notes/Styles.md")
        try folder.write("# Reading\n", to: "Field Notes/Reading List.md")
        try folder.write("# 2026\n", to: "Field Notes/Journal/2026.md")
        try folder.write("not Markdown", to: "Field Notes/cover.txt")
        app.services.settings.update { $0.checksSpelling = false }
        app.services.workspaceState.update(.folder(at: root)) { $0.expandedFolders = ["Journal"] }
        window = await app.window(.folder(at: root))
    }

    func cleanUp() {
        app.cleanUp()
        folder.cleanUp()
    }
}
