import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

/// What reads and rewrites notes without opening them: nothing of a locked one's text gets out, and with its key what
/// changes notes changes it too.
@Suite
struct LockedNoteReaderTests {
    private let key = NoteKey.unstretched()
    private var rewrites: RewriteExpectations { RewriteExpectations(keys: NoteKeyring(key)) }

    private func locked(_ text: String, _ path: String, in folder: TemporaryFolder) throws -> URL {
        let url = try folder.write(text, to: path)
        try MarkdownFileStore.lock(url, with: key)
        return url
    }

    private func text(of url: URL) throws -> String? {
        String(bytes: try LockedNoteEnvelope.open(Data(contentsOf: url), with: key), encoding: .utf8)
    }

    private func image(_ path: String, in folder: TemporaryFolder) throws -> URL {
        try FileTransferTests.image(at: path, in: folder)
        return folder.url.appendingPathComponent(path)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @Test
    func aLockedNoteGivesNoSummaryTagsPreviewOrMatches() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try locked("---\ntags: [secret]\n---\n\n- [ ] Body\n", "Note.md", in: folder)

        #expect(SummaryReader.read(url.path, known: nil) == .locked)
        guard case .read(_, let tags) = FrontMatterHead.read(url.path, known: nil) else {
            Issue.record("Its tags weren't read")
            return
        }
        #expect(tags.isEmpty)
        // Shorter than the envelope too, as a small limit reads it.
        for limit in [LockedNoteEnvelope.detectionLength, 65_536] {
            #expect(throws: MarkdownFileError.locked) { try MarkdownFileStart(of: url, limit: limit) }
        }
        #expect(WorkspaceSearcher.read(url) == nil)
        #expect(SyncFileReader.mergeableText(try Data(contentsOf: url)) == nil)
    }

    @Test
    func aTagIsAddedToALockedNoteOnlyWithItsKey() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try locked("# Kyoto\n", "Note.md", in: folder)
        #expect(throws: MarkdownFileError.locked) { try NoteTagWriter.write(.addTag("travel"), to: url, rewrites: nil) }

        let rewrites = rewrites
        let written = try #require(try NoteTagWriter.write(.addTag("travel"), to: url, rewrites: rewrites))
        #expect(try text(of: url)?.contains("travel") == true)
        try NoteTagWriter.undo(written, rewrites: rewrites)
        #expect(try text(of: url) == "# Kyoto\n")
    }

    @Test
    func aLockedNotesLinksFollowAMoveOnlyWithItsKey() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let index = try locked("[a](Plan.md)\n", "Index.md", in: folder)
        let unrelated = try locked("[a](Other.md)\n", "Unrelated.md", in: folder)
        let old = try folder.write("# Plan\n", to: "Plan.md")
        let new = folder.url.appendingPathComponent("Trip.md")
        try FileManager.default.moveItem(at: old, to: new)

        let without = LinkFollower.follow(from: old, to: new, in: [index, unrelated], rewrites: nil, reportingSkipped: true)
        #expect(without.followed.isEmpty)
        #expect(without.unrewritten == [index, unrelated])
        #expect(try text(of: index) == "[a](Plan.md)\n")

        let rewrites = rewrites
        let outcome = LinkFollower.follow(from: old, to: new, in: [index, unrelated], rewrites: rewrites, reportingSkipped: true)
        #expect(outcome.followed.map(\.url) == [index])
        #expect(outcome.unrewritten.isEmpty)
        #expect(try text(of: index) == "[a](Trip.md)\n")

        try FileManager.default.moveItem(at: new, to: old)
        #expect(LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: rewrites).isEmpty)
        #expect(try text(of: index) == "[a](Plan.md)\n")
    }

    @Test
    func aMovedLockedNoteTakesItsImageAndLinksWithItsKeyAndComesBack() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let markdown = "![p](assets/p.png) [o](Other.md)\n"
        let note = try locked(markdown, "Notes/Trip.md", in: folder)
        try folder.write("# Other\n", to: "Notes/Other.md")
        let image = try image("Notes/assets/p.png", in: folder)
        let archive = try folder.folder("Archive")
        let trash = DirectoryTrash(directory: folder.url.appendingPathComponent(".trash"))
        let request = { (rewrites: RewriteExpectations?) in
            AssetAwareMover.Request(
                item: note, folder: archive, mode: .move, crossesWorkspaces: false, rewrites: rewrites, root: folder.url
            )
        }

        let without = try AssetAwareMover.transfer(request(nil))
        #expect(without.unrewritten == [without.destination])
        #expect(try text(of: without.destination) == markdown)
        #expect(exists(image))
        try AssetAwareMover.undo(try #require(without.undo), trash: trash)

        let rewrites = rewrites
        let outcome = try AssetAwareMover.transfer(request(rewrites))
        #expect(outcome.unrewritten.isEmpty)
        #expect(try text(of: outcome.destination) == "![p](assets/p.png) [o](../Notes/Other.md)\n")
        #expect(!exists(image))
        let undo = try #require(outcome.undo)
        // Locked again since, it can't be checked.
        #expect(throws: FileUndoError.locked(outcome.destination)) { try AssetAwareMover.undo(undo, trash: trash) }
        try AssetAwareMover.undo(undo, trash: trash, rewrites: rewrites)
        #expect(try text(of: note) == markdown)
        #expect(exists(image))
    }

    @Test
    func aMovedLockedNoteUnlockedAndEditedSinceStaysWhereItLanded() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = DirectoryTrash(directory: folder.url.appendingPathComponent(".trash"))
        let note = try locked("Hi.\n", "Notes/Trip.md", in: folder)
        let archive = try folder.folder("Archive")
        let outcome = try AssetAwareMover.transfer(
            .init(item: note, folder: archive, mode: .move, crossesWorkspaces: false, rewrites: nil, root: folder.url)
        )
        _ = try image("Archive/assets/new.png", in: folder)
        let file = try MarkdownFileStore.read(outcome.destination, keys: NoteKeyring(key))
        try MarkdownFileStore.write(Array("Hi.\n\n![](assets/new.png)\n".utf8), as: file.form, to: outcome.destination)

        #expect(throws: FileUndoError.changed(outcome.destination)) {
            try AssetAwareMover.undo(try #require(outcome.undo), trash: trash, rewrites: rewrites)
        }
        #expect(exists(outcome.destination))
        #expect(!exists(note))
    }

    @Test
    func anImageALockedNoteMayShowStaysWhenAnotherNoteGoes() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = DirectoryTrash(directory: folder.url.appendingPathComponent(".trash"))
        let shared = try image("Notes/assets/shared.png", in: folder)
        let own = try image("Notes/assets/own.png", in: folder)
        let note = try folder.write("![](assets/shared.png) ![](assets/own.png)", to: "Notes/Note.md")
        _ = try locked("![](assets/shared.png)", "Notes/Locked.md", in: folder)

        let files = FileOperations(trash: trash)
        try files.putBack(try #require(try files.moveToTrash(note, root: folder.url, unsaved: [])), to: note)
        #expect(AssetAwareMover.ownImages(of: note, in: folder.url, unsaved: [], keys: nil).isEmpty)

        try FileOperations(trash: trash, keys: NoteKeyring(key)).moveToTrash(note, root: folder.url, unsaved: [])
        #expect(exists(shared))
        #expect(!exists(own))
    }

    @Test
    func aLockedNotePutBackFollowsItsNumberedImageWithItsKey() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let keys = NoteKeyring(key)
        let trash = RecentlyDeletedTrash(directory: folder.url.appendingPathComponent("Deleted"), ownRoot: folder.url, provider: nil)
        let note = try locked("![](assets/own.png)", "Notes/Note.md", in: folder)
        _ = try image("Notes/assets/own.png", in: folder)

        try FileOperations(trash: trash, keys: keys).moveToTrash(note, root: folder.url.appendingPathComponent("Notes"), unsaved: [])
        try folder.write("newer", to: "Notes/assets/own.png")
        let restored = try trash.restore(try #require(trash.items().first), keys: keys)
        #expect(restored.isRewritten)
        #expect(try text(of: note) == "![](assets/own-2.png)")
    }

    @Test
    func aLockedNoteIsMadeReadyToShareOnlyWithItsKey() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try locked("![s](../s.png)\n", "Notes/Trip.md", in: folder)
        _ = try image("s.png", in: folder)
        #expect(throws: MarkdownFileError.locked) {
            try AssetAwareMover.copyForSharing(note, in: folder.url, otherShares: [])
        }

        let copies = try AssetAwareMover.copyForSharing(note, in: folder.url, otherShares: [], rewrites: rewrites)
        #expect(copies.count == 1)
        #expect(try text(of: note) == "![s](assets/s.png)\n")
    }

    @Test
    func aSharedLockedNotesMediaAreReadOnlyWithItsKey() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        _ = try locked("![s](s.png)\n", "Trip.md", in: folder)
        let id = SyncRecordID(zone: .workspace(.notes), name: "file-1")
        let notes = [SharedMedia.Note(id: id, path: "Trip.md", digest: "d")]
        #expect(await SharedMedia.read(notes, in: folder.url, keys: nil).isEmpty)
        #expect(await SharedMedia.read(notes, in: folder.url, keys: NoteKeyring(key))[id]?.links.map(\.path) == ["s.png"])
    }
}
