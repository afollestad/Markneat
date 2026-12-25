import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// What this Mac marks files with by path (web images allowed, auto-naming) going with the file, not the path.
extension WorkspaceWindowModelTests {
    /// A file gone without Markneat moving or deleting it (in Finder, before the window opened, as the sidebar sees, or
    /// while it was open) takes its marks with it: a new file made where it was asks before loading web images, and
    /// isn't renamed after its first line. Files still there keep theirs.
    @Test
    func marksOfAFileGoneElsewhereDontPassToANewOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let state = app.services.workspaceState
        let notesWorkspace = WorkspaceRef.internal(.notes)
        let file = notes.appendingPathComponent("A.md")
        try Data("# A\n".utf8).write(to: file)
        try Data("# B\n".utf8).write(to: notes.appendingPathComponent("B.md"))
        for path in ["A.md", "B.md", "Gone.md"] {
            state.allowRemoteImages(path, in: notesWorkspace)
        }
        state.setAutoNamed(true, "A.md", in: notesWorkspace)

        let window = await app.window(notesWorkspace, sourceMode: false)
        try await waitUntil { !state.allowsRemoteImages("Gone.md", in: notesWorkspace) }
        #expect(state.allowsRemoteImages("A.md", in: notesWorkspace) && state.isAutoNamed("A.md", in: notesWorkspace))

        try FileManager.default.removeItem(at: file)
        window.filesChanged([WorkspaceFileEvent(path: file.resolvingSymlinksInPath().path, flags: [.removed])])
        try await waitUntil { !state.allowsRemoteImages("A.md", in: notesWorkspace) }
        #expect(!state.isAutoNamed("A.md", in: notesWorkspace))
        #expect(state.allowsRemoteImages("B.md", in: notesWorkspace))

        try Data("![x](https://example.invalid/x.png)\n".utf8).write(to: file)
        await window.open("A.md")
        #expect(window.openFile == "A.md")
        #expect(!window.allowsRemoteImages)

        // The open file gone, whose marks its session carried, once another opens; a folder made a file.
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try Data("# S\n".utf8).write(to: notes.appendingPathComponent("Sub/S.md"))
        state.allowRemoteImages("A.md", in: notesWorkspace)
        state.allowRemoteImages("Sub/S.md", in: notesWorkspace)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(at: notes.appendingPathComponent("Sub"))
        try Data("# Sub\n".utf8).write(to: notes.appendingPathComponent("Sub"))
        await window.open("B.md")
        try await waitUntil { state.markedFiles(in: notesWorkspace) == ["B.md"] }
        await window.deactivate()
    }

    /// Marks stay on files that are still there, though not where they were: one Markneat is moving (until the move
    /// carries them), the open file moved in Finder (whose session carries them), one in a linked folder that can't be
    /// reached, and every file of a workspace whose folder can't be.
    @Test
    func marksStayOnFilesStillThere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let state = app.services.workspaceState
        let notesWorkspace = WorkspaceRef.internal(.notes)
        let files = FileManager.default
        _ = try elsewhere.write("# E\n", to: "Drive/E.md")
        try files.createSymbolicLink(at: notes.appendingPathComponent("Ext"), withDestinationURL: elsewhere.url.appendingPathComponent("Drive"))
        try files.createDirectory(at: notes.appendingPathComponent("Trip"), withIntermediateDirectories: true)
        try files.createDirectory(at: notes.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try Data("# T\n".utf8).write(to: notes.appendingPathComponent("Trip/T.md"))
        try Data("# B\n".utf8).write(to: notes.appendingPathComponent("B.md"))
        for path in ["Trip/T.md", "B.md", "Ext/E.md"] {
            state.allowRemoteImages(path, in: notesWorkspace)
        }
        let window = await app.window(notesWorkspace, sourceMode: false)
        await window.open("B.md")

        window.renamingFrom.insert("Trip")
        try files.moveItem(at: notes.appendingPathComponent("Trip"), to: notes.appendingPathComponent("Archive/Trip"))
        try files.moveItem(at: notes.appendingPathComponent("B.md"), to: notes.appendingPathComponent("C.md"))
        try files.moveItem(at: elsewhere.url.appendingPathComponent("Drive"), to: elsewhere.url.appendingPathComponent("Away"))
        await window.checkMarkedFiles()?.value
        // B.md or C.md: the session hears of the move only if the system had already taken in its presenter.
        #expect(try state.markedFiles(in: notesWorkspace) == ["Trip/T.md", #require(window.openFile), "Ext/E.md"])
        window.renamingFrom.remove("Trip")

        try files.removeItem(at: notes)
        await window.checkMarkedFiles()?.value
        #expect(try state.markedFiles(in: notesWorkspace) == ["Trip/T.md", #require(window.openFile), "Ext/E.md"])
        await window.deactivate()
    }
}
