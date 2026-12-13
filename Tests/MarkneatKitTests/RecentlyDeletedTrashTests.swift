import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct RecentlyDeletedTrashTests {
    @Test
    func restoreBringsAnItemBackNumberedWhenItsNameIsTaken() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let note = try folder.write("one", to: "Own/Note.md")

        let waiting = try #require(try trash.trash(note))
        #expect(!FileManager.default.fileExists(atPath: note.path))
        let item = try #require(trash.items().first)
        #expect(item.url == waiting)
        #expect(item.original.path == note.path)

        try folder.write("two", to: "Own/Note.md")
        let restored = try trash.restore(item)
        #expect(restored.lastPathComponent == "Note 2.md")
        #expect(try contents(of: restored) == "one")
        #expect(trash.items().isEmpty)
    }

    @Test
    func anItemRestoresIntoItsFolderAfterThatMoved() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        try trash.trash(try folder.write("one", to: "Own/Plans/Note.md"))
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("Own/Plans"), to: folder.url.appendingPathComponent("Own/Ideas"))

        let restored = try trash.restore(try #require(trash.items().first))
        #expect(WorkspacePaths.relativePath(of: restored, in: folder.url) == "Own/Ideas/Note.md")
    }

    @Test
    func restoreRefusesWhileTheFolderItWasInIsGone() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let note = try folder.write("one", to: "Own/Trip/Note.md")
        try trash.trash(note)
        try trash.trash(folder.url.appendingPathComponent("Own/Trip"))

        let noteItem = try #require(trash.items().first { $0.name == "Note.md" })
        #expect(throws: FileUndoError.self) { try trash.restore(noteItem) }
        try trash.restore(try #require(trash.items().first { $0.name == "Trip" }))
        try trash.restore(noteItem)
        #expect(FileManager.default.fileExists(atPath: note.path))
    }

    @Test
    func anItemFromItsOwnRootGoesBackWhereThatRootIsNow() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("one", to: "Own/Trip/Note.md")
        try recentlyDeleted(in: folder, provider: RefusingTrash()).trash(note)
        // A copy, as a backup restored on another device is: the folder's bookmark finds nothing there.
        try FileManager.default.copyItem(at: folder.url.appendingPathComponent("Own"), to: folder.url.appendingPathComponent("Moved"))
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Own"))

        let moved = RecentlyDeletedTrash(
            directory: folder.url.appendingPathComponent("Recently Deleted"),
            ownRoot: folder.url.appendingPathComponent("Moved"),
            provider: RefusingTrash()
        )
        let restored = try moved.restore(try #require(moved.items().first))
        #expect(restored.path == folder.url.appendingPathComponent("Moved/Trip/Note.md").path)
    }

    @Test
    func putBackUndoesADeletion() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: recentlyDeleted(in: folder, provider: RefusingTrash()))
        let note = try folder.write("one", to: "Own/Note.md")

        let trashed = try #require(try files.moveToTrash(note))
        try files.putBack(trashed, to: note)
        #expect(try contents(of: note) == "one")
        #expect(recentlyDeleted(in: folder, provider: RefusingTrash()).items().isEmpty)
    }

    @Test
    func itemsOutsideItsOwnRootTryTheProviderFirst() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let provider = DirectoryTrash(directory: folder.url.appendingPathComponent("Provider"))
        let trash = recentlyDeleted(in: folder, provider: provider)
        let picked = try folder.write("a", to: "Picked/Note.md")
        let own = try folder.write("b", to: "Own/Note.md")

        let fromPicked = try #require(try trash.trash(picked))
        #expect(fromPicked.path.hasPrefix(provider.directory.path))
        try trash.trash(own)
        #expect(trash.items().map(\.original.path) == [own.path])

        let refusing = recentlyDeleted(in: folder, provider: RefusingTrash())
        try refusing.trash(try folder.write("c", to: "Picked/Other.md"))
        #expect(refusing.items().count == 2)
    }

    @Test
    func purgingRemovesWhatWaitedPastItsTime() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let start = Date(timeIntervalSinceReferenceDate: 0)
        try recentlyDeleted(in: folder, provider: RefusingTrash(), now: start).trash(try folder.write("old", to: "Own/Old.md"))
        let later = start.addingTimeInterval(RecentlyDeletedTrash.keptFor)
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash(), now: later)
        try trash.trash(try folder.write("new", to: "Own/New.md"))

        trash.purgeExpired()
        #expect(trash.items().map(\.name) == ["New.md", "Old.md"])

        let after = recentlyDeleted(in: folder, provider: RefusingTrash(), now: later.addingTimeInterval(1))
        after.purgeExpired()
        #expect(after.items().map(\.name) == ["New.md"])
    }

    private func recentlyDeleted(in folder: TemporaryFolder, provider: any FileTrashing, now: Date = Date()) -> RecentlyDeletedTrash {
        RecentlyDeletedTrash(
            directory: folder.url.appendingPathComponent("Recently Deleted"),
            ownRoot: folder.url.appendingPathComponent("Own"),
            provider: provider,
            now: { now }
        )
    }
}

private struct RefusingTrash: FileTrashing {
    func trash(_ url: URL) throws -> URL? {
        throw CocoaError(.featureUnsupported)
    }
}
