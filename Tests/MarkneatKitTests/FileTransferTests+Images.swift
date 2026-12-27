import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A moving note's images (`AssetAwareMover.unshared`, `TransferPlan.add`).
extension FileTransferTests {
    /// A workspace whose `Notes/Trip.md` shows `Notes/assets/p 1.png`.
    private func tripWorkspace() throws -> TemporaryFolder {
        let workspace = try TemporaryFolder()
        try workspace.write("![p](assets/p%201.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p 1.png", in: workspace)
        return workspace
    }

    /// Moves `tripWorkspace`'s note into `Archive`, and says whether its image stayed where it was; either way one lands
    /// beside the note.
    private func movesTrip(
        in workspace: TemporaryFolder,
        unsaved: [URL] = []
    ) throws -> (outcome: AssetAwareMover.Outcome, stayed: Bool) {
        let note = workspace.url.appendingPathComponent("Notes/Trip.md")
        let archive = try workspace.folder("Archive")
        let request = AssetAwareMover.Request(
            item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url, unsavedNotes: unsaved
        )
        let outcome = try AssetAwareMover.transfer(request)
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/p 1.png").path))
        return (outcome, FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
    }

    /// Once a note anywhere in the workspace comes to show it where it went, an undo leaves it there too.
    @Test
    func anUnsharedImageMovesWithItsNoteAndComesBack() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        try workspace.write("# Other\n\nNo pictures.\n", to: "Notes/Other.md")
        let (outcome, stayed) = try movesTrip(in: workspace)
        #expect(!stayed)
        #expect(try contents(of: outcome.destination) == "![p](assets/p%201.png)\n")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
        #expect(!FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Archive/assets").path))

        let again = try movesTrip(in: workspace).outcome
        try workspace.write("![p](../Archive/assets/p%201.png)\n", to: "Elsewhere/B.md")
        try AssetAwareMover.undo(try #require(again.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Archive/assets/p 1.png").path))
    }

    @Test
    func anUndoLeavesAnImageCopyANoteElsewhereShows() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        try workspace.write("![p](assets/p%201.png)\n", to: "Notes/Other.md")
        let (outcome, stayed) = try movesTrip(in: workspace)
        #expect(stayed)
        try workspace.write("![p](../Archive/assets/p%201.png)\n", to: "Elsewhere/B.md")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Archive/assets/p 1.png").path))
    }

    @Test
    func anUndoLooksPastWhatItCantRead() throws {
        for shared in [false, true] {
            let workspace = try tripWorkspace()
            defer { workspace.cleanUp() }
            try workspace.write(shared ? "![p](assets/p%201.png)\n" : "# Other\n", to: "Notes/Other.md")
            let outcome = try movesTrip(in: workspace).outcome
            let closed = try workspace.folder("Closed")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }

            try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
            #expect(!FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Archive/assets").path), "\(shared)")
            #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
        }
    }

    @Test
    func anImageAnotherNoteSpellsAnyWayIsCopied() throws {
        let spellings = [
            "![x](assets/P%201.PNG)",
            "![x](./assets/../assets/p%201.png)",
            "![x](assets/p%201%2Epng)",
            "<img src=\"assets/p 1.png\">",
            "<img src=\"assets/p&#32;1.png\">",
            "---\ncover: Notes/assets/p 1.png\n---",
            "---\ncover: Notes/assets/p%201.png\n---"
        ]
        for spelling in spellings {
            let workspace = try tripWorkspace()
            defer { workspace.cleanUp() }
            try workspace.write(spelling + "\n", to: "Notes/Other.md")
            #expect(try movesTrip(in: workspace).stayed, "\(spelling)")
        }
    }

    /// An image a note in a folder linked in from elsewhere shows, or that a symbolic link leads to, is copied.
    @Test
    func anImageALinkedNeighborShowsIsCopied() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        try elsewhere.write("![x](../Notes/assets/p%201.png)\n", to: "Ref.md")
        try FileManager.default.createSymbolicLink(at: workspace.url.appendingPathComponent("Linked"), withDestinationURL: elsewhere.url)
        #expect(try movesTrip(in: workspace).stayed)

        let aliased = try tripWorkspace()
        defer { aliased.cleanUp() }
        _ = try aliased.folder("Pics")
        let alias = aliased.url.appendingPathComponent("Pics/alias.png")
        try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: "../Notes/assets/p 1.png")
        #expect(try movesTrip(in: aliased).stayed)
    }

    @Test
    func anImageEmbeddedByNameOrInAFootnoteOrOnACanvasIsCopied() throws {
        let others = [
            ("Elsewhere/Other.md", "![[p 1.png|300]]\n"),
            ("Other.md", "Kyoto[^1].\n\n[^1]: ![x](Notes/assets/p%201.png)\n"),
            ("Board.canvas", "{\"nodes\":[{\"type\":\"file\",\"file\":\"Notes/assets/p 1.png\"}]}\n")
        ]
        for (path, text) in others {
            let workspace = try tripWorkspace()
            defer { workspace.cleanUp() }
            try workspace.write(text, to: path)
            #expect(try movesTrip(in: workspace).stayed, "\(path)")
        }
    }

    @Test
    func anUnreadableNoteKeepsEveryImageShared() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        let locked = try workspace.write("# Locked\n", to: "Locked.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        #expect(try movesTrip(in: workspace).stayed)
    }

    /// It points at the others where they are, rather than carrying every image in the workspace.
    @Test
    func aRootNoteOwnsOnlyTheImagesNobodyElseUses() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let index = try workspace.write("![k](Trips/k.png) ![x](assets/x.png)\n", to: "Index.md")
        try workspace.write("![k](k.png)\n", to: "Trips/Kyoto.md")
        try Self.image(at: "Trips/k.png", in: workspace)
        try Self.image(at: "assets/x.png", in: workspace)
        let archive = try workspace.folder("Archive")

        let request = AssetAwareMover.Request(item: index, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url)
        let outcome = try AssetAwareMover.transfer(request)
        #expect(try contents(of: outcome.destination) == "![k](../Trips/k.png) ![x](assets/x.png)\n")
        #expect(!FileManager.default.fileExists(atPath: archive.appendingPathComponent("Trips").path))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/x.png").path))
        #expect(!FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("assets/x.png").path))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Trips/k.png").path))
    }

    @Test
    func aFailedMovePutsBackTheImagesItTook() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        let note = workspace.url.appendingPathComponent("Notes/Trip.md")
        let archive = try workspace.folder("Archive")
        // A folder Markneat can't take the note out of, though its image folder lets the image go.
        let notes = workspace.url.appendingPathComponent("Notes")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path) }

        #expect(throws: (any Error).self) {
            try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        }
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.path).isEmpty)
    }

    /// An undo copies back, rather than moves, an image a note where it landed shows now; one whose old place is taken
    /// since leaves the move as it is.
    @Test
    func anUndoKeepsAMovedImageANoteThereShowsAndRefusesATakenPlace() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        let (outcome, stayed) = try movesTrip(in: workspace)
        #expect(!stayed)
        try workspace.write("![p](assets/p%201.png)\n", to: "Archive/Since.md")
        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Archive/assets/p 1.png").path))

        let taken = try tripWorkspace()
        defer { taken.cleanUp() }
        let moved = try movesTrip(in: taken)
        #expect(!moved.stayed)
        try Self.image(at: "Notes/assets/p 1.png", in: taken)
        #expect(throws: FileUndoError.self) { try AssetAwareMover.undo(try #require(moved.outcome.undo), trash: trash(in: taken)) }
        #expect(FileManager.default.fileExists(atPath: moved.outcome.destination.path))
    }

    /// A web page in a legacy encoding is read as it's encoded, and its character references as it reads them.
    @Test
    func aLegacyPageOrAnUnlistableFolderKeepsImagesShared() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        var page = "<p>Caf\u{E9}</p><img src=\"Notes/assets/p 1.png\">\n"
        // An even length, which UTF-16 would decode as something.
        page += page.count.isMultiple(of: 2) ? "" : " "
        try #require(page.data(using: .windowsCP1252)).write(to: workspace.url.appendingPathComponent("Page.html"))
        #expect(try movesTrip(in: workspace).stayed)

        let referenced = try tripWorkspace()
        defer { referenced.cleanUp() }
        try referenced.write("<img src=\"Notes/assets/p&#32;1.png\">\n", to: "Page.html")
        #expect(try movesTrip(in: referenced).stayed)

        let locked = try tripWorkspace()
        defer { locked.cleanUp() }
        let folder = try locked.folder("Locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        #expect(try movesTrip(in: locked).stayed)
    }

    /// One image a note spells two ways (in another case, where the volume ignores it) never fails the move: every
    /// spelling still leads to a file where the note lands.
    @Test
    func anImageSpelledTwoWaysMovesOnce() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![a](assets/p.png) ![b](assets/P.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        let archive = try workspace.folder("Archive")

        let request = AssetAwareMover.Request(item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url)
        let outcome = try AssetAwareMover.transfer(request)
        let landed = try contents(of: outcome.destination)
        for link in MarkdownReferences.candidates(in: landed) {
            let file = archive.appendingPathComponent(link.destination.removingPercentEncoding ?? link.destination)
            #expect(FileManager.default.fileExists(atPath: file.path), "\(link.destination)")
        }
    }

    /// Named where the note's rewrite doesn't follow, it's copied so that name still leads to it.
    @Test
    func anImageTheNoteNamesOutsideItsLinksIsCopied() throws {
        let own = [
            "---\ncover: \"[[Notes/assets/p 1.png]]\"\n---\n![p](assets/p%201.png)\n",
            "![p](assets/p%201.png)\n\n![[Notes/assets/p 1.png]]\n"
        ]
        for text in own {
            let workspace = try tripWorkspace()
            defer { workspace.cleanUp() }
            try workspace.write(text, to: "Notes/Trip.md")
            #expect(try movesTrip(in: workspace).stayed, "\(text)")
        }
    }

    @Test
    func anImageACanvasOrPageNamesEncodedIsCopied() throws {
        let others = [
            ("Board.canvas", "{\"nodes\":[{\"file\":\"Notes\\/assets\\/p\\u00201.png\"}]}\n"),
            ("Page.html", "<img src=\"Notes/assets/p%201%2Epng\">\n")
        ]
        for (path, text) in others {
            let workspace = try tripWorkspace()
            defer { workspace.cleanUp() }
            try workspace.write(text, to: path)
            #expect(try movesTrip(in: workspace).stayed, "\(path)")
        }
    }

    /// For an image the note spells in another case than the disk's, where the volume ignores case.
    @Test
    func anUndoPutsAMovedImageBackUnderItsOwnName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let keys = try workspace.url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        guard keys.volumeSupportsCaseSensitiveNames != true else {
            return
        }
        let note = try workspace.write("![p](assets/photo.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/Photo.PNG", in: workspace)
        let archive = try workspace.folder("Archive")
        let request = AssetAwareMover.Request(item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url)
        let outcome = try AssetAwareMover.transfer(request)
        let assets = workspace.url.appendingPathComponent("Notes/assets")
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).isEmpty)

        try AssetAwareMover.undo(try #require(outcome.undo), trash: trash(in: workspace))
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == ["Photo.PNG"])
    }

    /// Pasted screenshots share names across folders (each note's own `assets/image.png`); a path from the root to the
    /// image itself does keep it shared.
    @Test
    func anotherFolderOwnImageOfTheNameDoesntKeepItShared() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![](assets/image.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/image.png", in: workspace)
        let absolute = workspace.url.appendingPathComponent("Work/assets/image.png").path
        try workspace.write("![](assets/image.png) ![](Work/assets/image.png) <img src=\"\(absolute)\">\n", to: "Work/B.md")
        try workspace.write("x", to: "Work/assets/image.png")
        try workspace.write("{\"nodes\":[{\"file\":\"Work/assets/image.png\"}]}\n", to: "Board.canvas")
        let archive = try workspace.folder("Archive")
        let request = AssetAwareMover.Request(item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url)
        _ = try AssetAwareMover.transfer(request)
        #expect(!FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/image.png").path))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/image.png").path))

        let rooted = try tripWorkspace()
        defer { rooted.cleanUp() }
        try rooted.write("![](Notes/assets/p%201.png)\n", to: "Work/B.md")
        #expect(try movesTrip(in: rooted).stayed)
    }

    /// The moving note showing its image also by a path the move's rewrite doesn't follow (from the root, or absolute),
    /// or only by one the rewrite would have to change (climbing out and back in), copies it.
    @Test
    func anImageTheNoteReachesOtherwiseIsCopied() throws {
        for own in ["![](Notes/assets/p%201.png)", "<img src=\"{root}/Notes/assets/p 1.png\">"] {
            let workspace = try tripWorkspace()
            defer { workspace.cleanUp() }
            let text = "![p](assets/p%201.png) " + own.replacingOccurrences(of: "{root}", with: workspace.url.path) + "\n"
            try workspace.write(text, to: "Notes/Trip.md")
            #expect(try movesTrip(in: workspace).stayed, "\(own)")
        }
        let climbing = try tripWorkspace()
        defer { climbing.cleanUp() }
        try climbing.write("![p](../Notes/assets/p%201.png)\n", to: "Notes/Trip.md")
        #expect(try movesTrip(in: climbing).stayed)
    }

    /// A link CommonMark cuts at a space (`image (1).png`), which lenient renderers show whole, one whose path leads
    /// nowhere (which Obsidian then finds by name), a canvas card whose text holds a `?` after a file's name, and a page
    /// whose `<base>` sends its links elsewhere, all keep an image shared by its name.
    @Test
    func anImageNamedPastWhatLinksResolveIsCopied() throws {
        let cut = try TemporaryFolder()
        defer { cut.cleanUp() }
        let note = try cut.write("![](assets/image%20(1).png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/image (1).png", in: cut)
        try cut.write("![](../Notes/assets/image (1).png)\n", to: "Work/B.md")
        let archive = try cut.folder("Archive")
        _ = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: cut.url))
        #expect(FileManager.default.fileExists(atPath: cut.url.appendingPathComponent("Notes/assets/image (1).png").path))

        let missing = try tripWorkspace()
        defer { missing.cleanUp() }
        try missing.write("![x](Gone/p%201.png)\n", to: "Work/B.md")
        #expect(try movesTrip(in: missing).stayed)

        let carded = try tripWorkspace()
        defer { carded.cleanUp() }
        try carded.write("x", to: "Why")
        try carded.write("{\"nodes\":[{\"type\":\"text\",\"text\":\"Why? ![[p 1.png]]\"}]}\n", to: "Board.canvas")
        #expect(try movesTrip(in: carded).stayed)

        let based = try tripWorkspace()
        defer { based.cleanUp() }
        try based.write("<base href=\"../Notes/\"><img src=\"assets/p 1.png\">\n", to: "Pages/Page.html")
        try based.write("x", to: "Pages/assets/p 1.png")
        #expect(try movesTrip(in: based).stayed)
    }

    /// A link that leads nowhere names an image by its decoded name (`Q%26A.png`), which Obsidian then finds it by; a
    /// note that isn't on disk (`unsavedNotes`) keeps it only where the workspace reaches the note.
    @Test
    func aNameLeadingNowhereOrAnUnsavedNoteKeepsAnImageShared() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![q](assets/Q%26A.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/Q&A.png", in: workspace)
        try workspace.write("![q](Gone/Q%26A.png)\n", to: "Work/B.md")
        let archive = try workspace.folder("Archive")
        _ = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/Q&A.png").path))

        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let linked = try outside.write("# L\n", to: "Shared/Linked.md")
        let elsewhere = try outside.write("# E\n", to: "Elsewhere.md")
        // In its folders, gone; through the folder linked in as it's spelled there, gone, or by its own place; elsewhere.
        for (unsaved, stays) in [("Work/Gone.md", true), ("Shared/Gone.md", true), (linked.path, true), (elsewhere.path, false)] {
            let held = try tripWorkspace()
            defer { held.cleanUp() }
            try FileManager.default.createSymbolicLink(
                at: held.url.appendingPathComponent("Shared"), withDestinationURL: outside.url.appendingPathComponent("Shared")
            )
            let note = unsaved.hasPrefix("/") ? URL(fileURLWithPath: unsaved) : held.url.appendingPathComponent(unsaved)
            #expect(try movesTrip(in: held, unsaved: [note]).stayed == stays, "\(unsaved)")
        }
        // Gone, and spelled past `/private`, as the system spells the temporary folder the workspace is spelled without.
        let held = try tripWorkspace()
        defer { held.cleanUp() }
        let gone = URL(fileURLWithPath: "/private" + held.url.standardizedFileURL.path).appendingPathComponent("Work/Gone.md")
        #expect(!gone.path.hasPrefix(held.url.standardizedFileURL.path + "/"))
        #expect(try movesTrip(in: held, unsaved: [gone]).stayed)
    }

    /// A root note naming its image outside its links (front matter) copies it, as it may show it from where it lands;
    /// a copy of a root note, which owns none of its images, points at the rest where they are.
    @Test
    func aRootNoteCopiesWhatItNamesAndItsCopyPointsAtItsImages() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let index = try workspace.write("---\ncover: assets/x.png\n---\n![x](assets/x.png)\n", to: "Index.md")
        try Self.image(at: "assets/x.png", in: workspace)
        let archive = try workspace.folder("Archive")
        _ = try AssetAwareMover.transfer(.init(item: index, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/x.png").path))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("assets/x.png").path))

        // So too when nothing moves (a note won't save), or for a copy.
        for (mode, unsaved) in [(AssetAwareMover.Mode.move, ["Gone.md"]), (.copy, [])] {
            let held = try TemporaryFolder()
            defer { held.cleanUp() }
            let note = try held.write("---\ncover: assets/x.png\n---\n![x](assets/x.png)\n", to: "Index.md")
            try Self.image(at: "assets/x.png", in: held)
            let folder = try held.folder("Archive")
            let request = AssetAwareMover.Request(
                item: note, folder: folder, mode: mode, crossesWorkspaces: false, root: held.url,
                unsavedNotes: unsaved.map(held.url.appendingPathComponent)
            )
            _ = try AssetAwareMover.transfer(request)
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets/x.png").path), "\(mode)")
        }

        let copied = try TemporaryFolder()
        defer { copied.cleanUp() }
        let root = try copied.write("![x](assets/x.png)\n", to: "Index.md")
        try Self.image(at: "assets/x.png", in: copied)
        let trips = try copied.folder("Trips")
        let outcome = try AssetAwareMover.transfer(.init(item: root, folder: trips, mode: .copy, crossesWorkspaces: false, root: copied.url))
        #expect(try contents(of: outcome.destination) == "![x](../assets/x.png)\n")
        #expect(!FileManager.default.fileExists(atPath: trips.appendingPathComponent("assets").path))
    }

    /// A letter with a nukta, typed as one character.
    @Test
    func anImageNamedInBanglaStaysForTheOtherNoteShowingIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let name = "\u{9B8}\u{9AE}\u{9DF}.png"
        try Self.image(at: name, in: workspace)
        let note = try workspace.write("![x](\(name))\n", to: "A.md")
        try workspace.write("![x](\(name))\n", to: "B.md")
        let folder = try workspace.folder("Trips")

        _ = try AssetAwareMover.transfer(.init(item: note, folder: folder, mode: .move, crossesWorkspaces: false, root: workspace.url))

        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent(name).path))
    }

    @Test
    func aToolsFolderDoesntKeepAnImageShared() throws {
        let workspace = try tripWorkspace()
        defer { workspace.cleanUp() }
        try workspace.write("![x](../../Notes/assets/p%201.png)\n", to: "node_modules/pkg/README.md")
        #expect(try !movesTrip(in: workspace).stayed)
    }
}
