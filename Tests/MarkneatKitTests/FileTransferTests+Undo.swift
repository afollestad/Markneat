import CryptoKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Undoing a transfer (`AssetAwareMover.undo(_:trash:)`) and putting a trashed item back (`FileOperations.putBack`).
extension FileTransferTests {
    func trash(in workspace: TemporaryFolder) -> DirectoryTrash {
        DirectoryTrash(directory: workspace.url.appendingPathComponent(".Trash-test", isDirectory: true))
    }

    /// A move undone puts the note back as it was, byte for byte, and the image copies it carried to the Trash.
    @Test
    func anUndoneMovePutsTheNoteBackAsItWasAndItsCopiesInTheTrash() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let markdown = "![p](assets/p%201.png)\n\n![s](<../shared/s.png>)\n\n[o](Other.md \"T\")\n"
        let note = try workspace.write(markdown, to: "Notes/Trip.md")
        try workspace.write("# Other\n", to: "Notes/Other.md")
        try Self.image(at: "Notes/assets/p 1.png", in: workspace)
        try Self.image(at: "shared/s.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))
        let undo = try #require(outcome.undo)
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/p 1.png").path))

        try AssetAwareMover.undo(undo, trash: trash(in: workspace))

        #expect(try contents(of: note) == markdown)
        #expect(!FileManager.default.fileExists(atPath: outcome.destination.path))
        #expect(!FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets").path), "Its copy, and the folder made for it")
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
    }

    /// A folder moved and undone comes back whole, its notes that pointed out of it as they were.
    @Test
    func anUndoneFolderMoveComesBackWhole() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let inside = "[b](B.md) ![s](../shared/s.png)\n"
        try workspace.write(inside, to: "Trip/A.md")
        try workspace.write("# B\n", to: "Trip/B.md")
        try Self.image(at: "shared/s.png", in: workspace)
        let trip = workspace.url.appendingPathComponent("Trip")
        let archive = try workspace.folder("Archive/2026")
        let outcome = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        #expect(try contents(of: outcome.destination.appendingPathComponent("A.md")) != inside)

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))

        #expect(try contents(of: trip.appendingPathComponent("A.md")) == inside)
        #expect(try contents(of: trip.appendingPathComponent("B.md")) == "# B\n")
        #expect(!FileManager.default.fileExists(atPath: outcome.destination.path))
    }

    /// A copy undone goes to the Trash with the image copies it made; the original stays as it is.
    @Test
    func anUndoneCopyGoesToTheTrash() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](p.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .copy, crossesWorkspaces: false))

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))

        #expect(!FileManager.default.fileExists(atPath: outcome.destination.path))
        #expect(!FileManager.default.fileExists(atPath: archive.appendingPathComponent("p.png").path))
        #expect(try contents(of: note) == "![p](p.png)\n")
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/p.png").path))
    }

    /// Undoing never writes over a change: a note edited since, something in the way, or the item gone refuses before
    /// anything is touched. An image copy changed since stays.
    @Test
    func anUndoRefusesWhatChangedSince() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](assets/p.png) [o](Other.md)\n", to: "Notes/Trip.md")
        try workspace.write("# Other\n", to: "Notes/Other.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))
        let undo = try #require(outcome.undo)
        let trash = trash(in: workspace)

        try Data("edited\n".utf8).write(to: outcome.destination)
        #expect(throws: FileUndoError.changed(outcome.destination)) { try AssetAwareMover.undo(undo, trash: trash) }
        try workspace.write("# Taken\n", to: "Notes/Trip.md")
        #expect(throws: FileUndoError.placeTaken(note)) { try AssetAwareMover.undo(undo, trash: trash) }
        try FileManager.default.removeItem(at: outcome.destination)
        #expect(throws: FileUndoError.gone(outcome.destination)) { try AssetAwareMover.undo(undo, trash: trash) }
        #expect(try contents(of: note) == "# Taken\n")
    }

    /// An image copy edited since the move stays where it is when the move is undone.
    @Test
    func anUndoneMoveKeepsACopyChangedSince() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](p.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))
        try Data([1, 2, 3]).write(to: archive.appendingPathComponent("p.png"))

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))

        #expect(try contents(of: note) == "![p](p.png)\n")
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("p.png").path))
    }

    /// A rewrite's reversal gives back the bytes as they were from the rewritten ones alone.
    @Test
    func aRewritesReversalGivesBackTheBytes() {
        let markdown = "Ünïcode ![a](a.png) and [b](<b c.md>) then <img src=\"d.png\"> [e](a.png)\n"
        let rewrite = rewritten(markdown, ["a.png": "../x/a%20long%20name.png", "b c.md": "y.md", "d.png": "z/d.png"])
        #expect(rewrite.isChanged)
        #expect(rewrite.reversal.undo(rewrite.bytes) == Array(markdown.utf8))
        #expect(rewritten(markdown, [:]).reversal.isEmpty)
    }

    /// Only path links', only those it wrote: one in code, which reads the same, stays.
    @Test
    func aRewriteTellsWhatItAndItsReversalDoToLinks() {
        let markdown = "![](a.png) [[a.png]] [b](<b c.md>) ![](d.png)\n\n`![](a.png)`\n"
        let mapping = ["a.png": "x/a.png", "b c.md": "y%20z.md"]
        let rewrite = MarkdownReferences.rewrite(Array(markdown.utf8), { mapping[$0] }, wiki: { mapping[$0] })

        #expect(rewrite.renames == [.init(old: "a.png", new: "x/a.png"), .init(old: "b c.md", new: "y%20z.md")])
        #expect(rewrite.reversal.renames == [.init(old: "x/a.png", new: "a.png"), .init(old: "y%20z.md", new: "b c.md")])
    }

    /// A trashed item goes back where it was, only while nothing has taken its place.
    @Test
    func aTrashedItemGoesBackWhereItWas() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("# Trip\n", to: "Notes/Trip.md")
        let operations = FileOperations(trash: trash(in: workspace))
        let trashed = try #require(try operations.moveToTrash(note, root: nil, unsaved: []))
        #expect(!FileManager.default.fileExists(atPath: note.path))

        try workspace.write("# New\n", to: "Notes/Trip.md")
        #expect(throws: FileUndoError.placeTaken(note)) { try operations.putBack(trashed, to: note) }
        try FileManager.default.removeItem(at: note)
        try operations.putBack(trashed, to: note)
        #expect(try contents(of: note) == "# Trip\n")
        #expect(throws: FileUndoError.gone(note)) { try operations.putBack(trashed, to: note) }
    }

    /// Another item put where a trashed one was in the Trash, once that was emptied, isn't taken for it.
    @Test
    func anotherItemWhereATrashedOneWasStays() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("# Trip\n", to: "Notes/Trip.md")
        let operations = FileOperations(trash: trash(in: workspace))
        let trashed = try #require(try operations.moveToTrash(note, root: nil, unsaved: []))
        try FileManager.default.removeItem(at: trashed.url)
        try Data("# Other\n".utf8).write(to: trashed.url)

        #expect(throws: FileUndoError.gone(note)) { try operations.putBack(trashed, to: note) }
        #expect(!FileManager.default.fileExists(atPath: note.path))
    }

    /// A symbolic link leading nowhere from the Trash is still there to put back, as it was.
    @Test
    func aTrashedLinkGoesBack() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Real\n", to: "Notes/Real.md")
        let link = workspace.url.appendingPathComponent("Notes/Link.md")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "Real.md")
        let operations = FileOperations(trash: trash(in: workspace))
        let trashed = try #require(try operations.moveToTrash(link, root: nil, unsaved: []))

        try operations.putBack(trashed, to: link)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "Real.md")
        #expect(try contents(of: link) == "# Real\n")
    }

    /// A moved symbolic link, re-aimed as it went, goes back leading where it did.
    @Test
    func anUndoneLinkMoveLeadsWhereItDid() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Real\n", to: "Notes/Real.md")
        let link = workspace.url.appendingPathComponent("Notes/Sub/Link.md")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../Real.md")
        let outcome = try AssetAwareMover.transfer(.init(item: link, folder: workspace.url, mode: .move, crossesWorkspaces: false))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: outcome.destination.path) == "Notes/Real.md")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "../Real.md")
        #expect(try contents(of: link) == "# Real\n")
    }

    /// A copy that gained a file, or had one change, since isn't undone: it would go to the Trash with it. So too inside
    /// a package or a tool's folder, which the copy took whole.
    @Test(arguments: ["New.md", "A.md", "Map.bundle/Contents/x", ".git/config", ".git/New"])
    func anUndoneCopyRefusesWhatWasAddedSince(written: String) throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# A\n", to: "Trip/A.md")
        try workspace.write("p", to: "Trip/Map.bundle/Contents/x")
        try workspace.write("[core]\n", to: "Trip/.git/config")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(
            item: workspace.url.appendingPathComponent("Trip"), folder: archive, mode: .copy, crossesWorkspaces: false
        ))
        try workspace.write("Changed since\n", to: "Archive/Trip/" + written)

        #expect(throws: FileUndoError.changed(outcome.destination)) {
            try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        }
        #expect(try String(contentsOf: archive.appendingPathComponent("Trip/" + written), encoding: .utf8) == "Changed since\n")
    }

    /// A note a moved folder carried, edited since, isn't moved back: what the edit points at from where it landed would
    /// break.
    @Test
    func anUndoneFolderMoveRefusesANoteEditedSince() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("[b](B.md)\n", to: "Trip/A.md")
        try workspace.write("# B\n", to: "Trip/B.md")
        let trip = workspace.url.appendingPathComponent("Trip")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        let edited = outcome.destination.appendingPathComponent("B.md")
        try Data("# B, edited\n".utf8).write(to: edited)

        #expect(throws: FileUndoError.changed(edited)) {
            try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        }
    }

    /// A moved note Markneat saved since, unchanged (the save swaps in a file with a new number), is still the one moved.
    @Test
    func anUndoneMoveTakesANoteSavedSince() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("# Trip\n", to: "Notes/Trip.md")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))
        let before = try #require(FileIdentity(of: outcome.destination))
        try MarkdownFileStore.write(Array("# Trip\n".utf8), as: MarkdownFileForm(encoding: .utf8(byteOrderMark: false)), to: outcome.destination)
        #expect(FileIdentity(of: outcome.destination)?.file != before.file, "Saved as a new file")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(try contents(of: note) == "# Trip\n")
    }

    /// An image copy another note shows by a percent-encoded spelling of its name stays.
    @Test
    func anUndoneMoveKeepsACopyShownByAnEncodedName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let trip = try workspace.write("![p](assets/image%20(1).png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/image (1).png", in: workspace)
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        try workspace.write("![p](assets/image%20%281%29.png)\n", to: "Archive/Other.md")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/image (1).png").path))
    }

    /// A moved link replaced since by a file isn't undone: re-aiming it would replace the file with a link.
    @Test
    func anUndoneLinkMoveRefusesAFileInItsPlace() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Real\n", to: "Notes/Real.md")
        let link = workspace.url.appendingPathComponent("Notes/Link.md")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "Real.md")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: link, folder: archive, mode: .move, crossesWorkspaces: false))
        try FileManager.default.removeItem(at: outcome.destination)
        try Data("# Mine\n".utf8).write(to: outcome.destination)

        #expect(throws: FileUndoError.gone(outcome.destination)) {
            try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        }
        #expect(try contents(of: outcome.destination) == "# Mine\n")
    }

    /// An image copy a note beside it shows now, as one moved there later took it for its own, stays when the move that
    /// made it is undone.
    @Test
    func anUndoneMoveKeepsACopyAnotherNoteShows() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let trip = try workspace.write("![p](img/p.png)\n", to: "Notes/Trip.md")
        let other = try workspace.write("![p](img/p.png)\n", to: "Notes/Other.md")
        try Self.image(at: "Notes/img/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let first = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        _ = try AssetAwareMover.transfer(.init(item: other, folder: archive, mode: .move, crossesWorkspaces: false))

        try AssetAwareMover.undo(try #require(first.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("img/p.png").path))
        #expect(try contents(of: trip) == "![p](img/p.png)\n")
    }

    /// A copy Finder has only shown, writing its `.DS_Store`, still undoes.
    @Test
    func anUndoneCopyIgnoresWhatFinderWrites() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# A\n", to: "Trip/A.md")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(
            item: workspace.url.appendingPathComponent("Trip"), folder: archive, mode: .copy, crossesWorkspaces: false
        ))
        try Data([0]).write(to: outcome.destination.appendingPathComponent(".DS_Store"))

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(!FileManager.default.fileExists(atPath: outcome.destination.path))
    }

    /// A copied link to a folder is the link alone: what's in the folder it leads to changing since doesn't stop the undo.
    @Test
    func anUndoneCopyOfAFolderLinkIsTheLinkAlone() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# S\n", to: "Shared/S.md")
        let link = workspace.url.appendingPathComponent("Notes/Shared")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../Shared")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: link, folder: archive, mode: .copy, crossesWorkspaces: false))
        try workspace.write("# S, edited\n", to: "Shared/S.md")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(!FileNames.exists(outcome.destination))
        #expect(try contents(of: workspace.url.appendingPathComponent("Shared/S.md")) == "# S, edited\n")
    }

    /// An image copy two folders down from its note, shown by another note moved there since, in another spelling of
    /// its case, stays.
    @Test
    func anUndoneMoveKeepsADeepCopyAnotherNoteShows() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let trip = try workspace.write("![p](img/2024/p.png)\n", to: "Src/Trip.md")
        let other = try workspace.write("![p](IMG/2024/P.png)\n", to: "Src/Other.md")
        try Self.image(at: "Src/img/2024/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let first = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        _ = try AssetAwareMover.transfer(.init(item: other, folder: archive, mode: .move, crossesWorkspaces: false))

        try AssetAwareMover.undo(try #require(first.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("img/2024/p.png").path))
    }

    /// A copied note written back as it was, as its own move's undo leaves it, still lets the copy undo.
    @Test
    func anUndoneCopyTakesANoteWrittenBackAsItWas() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("[o](Other.md)\n", to: "Notes/A.md")
        try workspace.write("# Other\n", to: "Notes/Other.md")
        let copied = try AssetAwareMover.transfer(.init(item: note, folder: try workspace.folder("X"), mode: .copy, crossesWorkspaces: false))
        let sub = try workspace.folder("X/Sub")
        let moved = try AssetAwareMover.transfer(.init(item: copied.destination, folder: sub, mode: .move, crossesWorkspaces: false))
        try AssetAwareMover.undo(try #require(moved.undo), trash: trash(in: workspace))

        try AssetAwareMover.undo(try #require(copied.undo), trash: trash(in: workspace))
        #expect(!FileManager.default.fileExists(atPath: copied.destination.path))
    }

    /// Another file put where a moved one landed isn't moved back for it.
    @Test
    func anUndoneMoveRefusesAnotherFileWhereItLanded() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("# Trip\n", to: "Notes/Trip.md")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))
        try FileManager.default.removeItem(at: outcome.destination)
        try Data("# Trip\n".utf8).write(to: outcome.destination)

        #expect(throws: FileUndoError.gone(outcome.destination)) {
            try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        }
        #expect(!FileManager.default.fileExists(atPath: note.path))
    }

    /// A note added to a moved folder since isn't moved back with it: its links from there would break.
    @Test
    func anUndoneFolderMoveRefusesANoteAddedSince() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# A\n", to: "Trip/A.md")
        let trip = workspace.url.appendingPathComponent("Trip")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        try workspace.write("[b](../../Budget.md)\n", to: "Archive/Trip/New.md")

        #expect(throws: FileUndoError.changed(outcome.destination)) {
            try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        }
    }

    /// A copy whose name isn't all ASCII, shown by another note in a percent-encoded spelling, stays.
    @Test
    func anUndoneMoveKeepsACopyShownByAnEncodedUnicodeName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let trip = try workspace.write("![p](Fotoğraf.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/Fotoğraf.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        try workspace.write("![p](Foto%C4%9Fraf.png)\n", to: "Archive/Other.md")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("Fotoğraf.png").path))
    }

    /// A note in a moved folder renamed only in case since is the same note, where the volume doesn't tell case apart:
    /// the move still undoes.
    @Test(.enabled(if: FileManager.default.temporaryDirectoryIsCaseInsensitive, "The temporary folder's volume tells case apart"))
    func anUndoneFolderMoveTakesANoteRenamedInCase() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# A\n", to: "Trip/a.md")
        let trip = workspace.url.appendingPathComponent("Trip")
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: trip, folder: archive, mode: .move, crossesWorkspaces: false))
        let landed = archive.appendingPathComponent("Trip")
        try FileManager.default.moveItem(at: landed.appendingPathComponent("a.md"), to: landed.appendingPathComponent("A.md"))

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: trip.appendingPathComponent("A.md").path))
    }

    /// An undone move whose note, put back, names by a path another file now ends with too is reported, and still lets
    /// go of the image copies it no longer shows.
    @Test
    func anUndoneMoveReportsAMisnamedNoteAndStillTrashesItsCopies() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("[[Notes/A]] ![p](pic.png)\n", to: "Sub/Notes/A.md")
        try Self.image(at: "Sub/Notes/pic.png", in: workspace)
        let archive = try workspace.folder("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        #expect(try contents(of: outcome.destination) == "[[Archive/A]] ![p](pic.png)\n")
        try workspace.write("# Other\n", to: "X/Notes/A.md")

        let unrestored = try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(try contents(of: note) == "[[Notes/A]] ![p](pic.png)\n")
        #expect(unrestored.map(\.lastPathComponent) == ["A.md"])
        #expect(!FileManager.default.fileExists(atPath: archive.appendingPathComponent("pic.png").path))
    }
}
