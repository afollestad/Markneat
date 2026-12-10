import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A note made ready to share (`AssetAwareMover.copyForSharing`).
extension FileTransferTests {
    private func share(
        _ path: String,
        in workspace: TemporaryFolder,
        otherShares: [String] = [],
        unsaved: [String] = [],
        madeEarlier: Set<URL> = [],
        rewrites: RewriteExpectations? = nil
    ) throws -> AssetAwareMover.SharingCopies {
        try AssetAwareMover.copyForSharing(
            workspace.url.appendingPathComponent(path),
            in: workspace.url,
            otherShares: Set(otherShares.map(workspace.url.appendingPathComponent)),
            unsavedNotes: unsaved.map(workspace.url.appendingPathComponent),
            madeEarlier: madeEarlier,
            rewrites: rewrites
        )
    }

    private func exists(_ path: String, in workspace: TemporaryFolder) -> Bool {
        FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent(path).path)
    }

    @Test
    func aNoteSharedAloneWithItsOwnImagesStaysAsItIs() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let markdown = "![p](assets/p.png)\n\n[o](../Other.md)\n"
        let note = try workspace.write(markdown, to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        try workspace.write("No pictures.\n", to: "Other.md")

        #expect(try share("Notes/Trip.md", in: workspace).counts == .init(count: 0, isComplete: true))
        #expect(try contents(of: note) == markdown)
        #expect(!exists("Notes/assets/p-2.png", in: workspace))
    }

    /// Every way the note names the image leads to one copy, its fragment kept; the original stays for what else may
    /// reach it.
    @Test
    func anImageAboveTheNotesFolderIsCopiedBesideIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![s](<../shared/Sun Set.png>)\n\n<img src=\"../shared/Sun%20Set.png#x\">\n", to: "Notes/Trip.md")
        try Self.image(at: "shared/Sun Set.png", in: workspace)
        let rewrites = RewriteExpectations()

        #expect(try share("Notes/Trip.md", in: workspace, rewrites: rewrites).counts == .init(count: 1, isComplete: true))
        let rewritten = "![s](<assets/Sun-Set.png>)\n\n<img src=\"assets/Sun-Set.png#x\">\n"
        #expect(try contents(of: note) == rewritten)
        #expect(exists("Notes/assets/Sun-Set.png", in: workspace))
        #expect(exists("shared/Sun Set.png", in: workspace))
        let base = MarkdownFileStore.digest(ofText: Array("![s](<../shared/Sun Set.png>)\n\n<img src=\"../shared/Sun%20Set.png#x\">\n".utf8))
        #expect(rewrites.base(of: MarkdownFileStore.digest(ofText: Array(rewritten.utf8)), over: base) != nil)
    }

    @Test
    func anImageAnotherNoteShowsIsCopiedUnderAFreeName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](assets/p.png) ![q](q.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        try Self.image(at: "Notes/q.png", in: workspace)
        let other = try workspace.write("![p](Notes/assets/p.png)\n", to: "Other.md")

        #expect(try share("Notes/Trip.md", in: workspace).counts == .init(count: 1, isComplete: true))
        #expect(try contents(of: note) == "![p](assets/p-2.png) ![q](q.png)\n")
        #expect(try contents(of: other) == "![p](Notes/assets/p.png)\n")
        #expect(exists("Notes/assets/p.png", in: workspace))
    }

    @Test
    func anImageInAnotherShareIsCopied() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](p.png)\n", to: "Trip.md")
        try Self.image(at: "p.png", in: workspace)

        #expect(try share("Trip.md", in: workspace, otherShares: ["p.png"]).counts == .init(count: 1, isComplete: true))
        #expect(try contents(of: note) == "![p](assets/p.png)\n")
    }

    @Test
    func whileANoteInTheWorkspaceIsUnsavedEveryImageIsCopied() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](p.png)\n", to: "Trip.md")
        try Self.image(at: "p.png", in: workspace)
        try workspace.write("Draft.\n", to: "Draft.md")

        #expect(try share("Trip.md", in: workspace, unsaved: ["Draft.md"]).counts == .init(count: 1, isComplete: true))
        #expect(try contents(of: note) == "![p](assets/p.png)\n")
    }

    @Test
    func theCopiesAFailedShareMadeAreTheNotesOwnWhenTriedAgain() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](p.png)\n", to: "Trip.md")
        try Self.image(at: "p.png", in: workspace)
        try workspace.write("Draft.\n", to: "Draft.md")
        let first = try share("Trip.md", in: workspace, unsaved: ["Draft.md"])

        #expect(first.files.map(\.lastPathComponent) == ["p.png"])
        #expect(try share("Trip.md", in: workspace, unsaved: ["Draft.md"], madeEarlier: first.files).counts == .init(count: 0, isComplete: true))
        #expect(try contents(of: note) == "![p](assets/p.png)\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.url.appendingPathComponent("assets").path) == ["p.png"])

        try workspace.write("![p](assets/p.png)\n", to: "Other.md")
        #expect(try share("Trip.md", in: workspace, unsaved: ["Draft.md"], madeEarlier: first.files).counts == .init(count: 1, isComplete: true))
        #expect(try contents(of: note) == "![p](assets/p-2.png)\n", "Another note shows it now")
    }

    @Test
    func aNoteThatCantBeRewrittenTakesItsCopiesBack() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![s](../shared/s.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "shared/s.png", in: workspace)
        try Self.image(at: "Notes/assets/keep.png", in: workspace)
        // Its folder takes no new file, as the note's write needs, though `assets` takes the copy.
        let notes = workspace.url.appendingPathComponent("Notes")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path) }

        #expect(throws: (any Error).self) { try share("Notes/Trip.md", in: workspace) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: notes.appendingPathComponent("assets").path) == ["keep.png"])
        #expect(try contents(of: note) == "![s](../shared/s.png)\n")
    }
}

private extension AssetAwareMover.SharingCopies {
    /// What a test compares: `files` lie in each test's own folder.
    var counts: Self {
        Self(count: count, isComplete: isComplete)
    }
}
