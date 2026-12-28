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
        leavingOut: Set<String> = [],
        unsaved: [String] = [],
        madeEarlier: Set<URL> = [],
        rewrites: RewriteExpectations? = nil
    ) throws -> AssetAwareMover.SharingCopies {
        try AssetAwareMover.copyForSharing(
            workspace.url.appendingPathComponent(path),
            in: workspace.url,
            otherShares: Set(otherShares.map(workspace.url.appendingPathComponent)),
            leavingOut: .init(links: leavingOut),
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

    /// One the note shows by a link that isn't left out too is shared, so it isn't named.
    @Test
    func filesLeftOutAreNamedBesideTheCopiesMade() throws {
        let workspace = try TemporaryFolder()
        let outside = try TemporaryFolder()
        defer {
            workspace.cleanUp()
            outside.cleanUp()
        }
        try Self.image(at: "photo.png", in: outside)
        try Self.image(at: "map.png", in: workspace)
        let alias = workspace.url.appendingPathComponent("alias.png")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: workspace.url.appendingPathComponent("map.png"))
        let photo = "../../\(outside.url.lastPathComponent)/photo.png"
        try Self.image(at: "whole.png", in: workspace)
        try FileManager.default.createDirectory(at: workspace.url.appendingPathComponent("More"), withIntermediateDirectories: true)
        try Self.image(at: "More/whole.png", in: workspace)
        let whole = workspace.url.appendingPathComponent("whole.png")
        let more = workspace.url.appendingPathComponent("More/whole.png")
        let note = try workspace.write(
            "![a](../alias.png) ![m](../map.png)\n\n![p](\(photo))\n\n![w](\(whole.path)) ![f](\(more.absoluteString))\n", to: "Notes/Trip.md"
        )
        let left = try #require(SharedMedia.name(of: "../alias.png"))

        let copies = try share("Notes/Trip.md", in: workspace, leavingOut: [left])

        #expect(copies.count == 1)
        #expect(copies.leftOut == ["photo.png", "whole.png", "whole.png"])
        #expect(try contents(of: note).contains(photo))
    }

    /// The next line's quote marker reads as the tag's end, so the link can't be rewritten safely.
    @Test(arguments: ["map.png", "Notes/map.png"])
    func aFileWhoseLinkCantBeRewrittenIsNamed(path: String) throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try Self.image(at: path, in: workspace)
        let markdown = "> <img\n> src=\"\(path == "map.png" ? "../" : "")map.png\">\n"
        let note = try workspace.write(markdown, to: "Notes/Trip.md")

        let copies = try share("Notes/Trip.md", in: workspace, otherShares: [path])

        #expect(copies.count == 0 && copies.leftOut == ["map.png"])
        #expect(try contents(of: note) == markdown)
    }

    /// Too large to sync, or even to copy.
    @Test
    func largeVideosStayWhereTheyAreAndAreNamed() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let markdown = "![](big.mov) ![](../far.mov) ![](../huge.mov)\n"
        let note = try workspace.write(markdown, to: "Notes/Trip.md")
        for (path, megabytes) in [("Notes/big.mov", 60), ("far.mov", 60), ("huge.mov", 300)] {
            let file = try FileHandle(forWritingTo: workspace.write("", to: path))
            try file.truncate(atOffset: UInt64(megabytes) << 20)
            try file.close()
        }

        let copies = try share("Notes/Trip.md", in: workspace)

        #expect(copies.count == 0 && copies.leftOut == ["big.mov", "far.mov", "huge.mov"])
        #expect(try contents(of: note) == markdown)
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
