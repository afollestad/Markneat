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
        let restored = try trash.restore(item).url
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

        let restored = try trash.restore(try #require(trash.items().first)).url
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
        let restored = try moved.restore(try #require(moved.items().first)).url
        #expect(restored.path == folder.url.appendingPathComponent("Moved/Trip/Note.md").path)
    }

    @Test
    func putBackUndoesADeletion() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let files = FileOperations(trash: recentlyDeleted(in: folder, provider: RefusingTrash()))
        let note = try folder.write("one", to: "Own/Note.md")

        let trashed = try #require(try files.moveToTrash(note, root: nil, unsaved: []))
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
    func withoutAProviderAnItemOutsideItsOwnRootWaitsHere() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: nil)
        let picked = try folder.write("a", to: "Picked/Note.md")

        try trash.trash(picked)
        #expect(trash.items().map(\.original.path) == [picked.path])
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

    @Test(arguments: [false, true])
    func purgingKeepsAnItemWhoseRecordCantBeReadUntilItsTime(isDamaged: Bool) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let waiting = try #require(try trash.trash(try folder.write("one", to: "Own/Note.md")))
        let record = waiting.deletingLastPathComponent().appendingPathExtension("json")
        if isDamaged {
            try Data("{".utf8).write(to: record)
        } else {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: record.path)
        }

        trash.purgeExpired()
        #expect(try contents(of: waiting) == "one")

        let past = Date().addingTimeInterval(RecentlyDeletedTrash.keptFor + 60)
        recentlyDeleted(in: folder, provider: RefusingTrash(), now: past).purgeExpired()
        #expect(!FileManager.default.fileExists(atPath: waiting.path))
    }

    @Test
    func purgingKeepsTheRecordOfAnItemWhoseFolderCantBeRead() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let own = try #require(try trash.trash(try folder.write("one", to: "Own/Note.md"))).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: own.path)

        trash.purgeExpired()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: own.path)
        #expect(trash.items().count == 1)
    }

    @Test
    func purgingRemovesARecordWithoutItsFolder() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let waiting = try #require(try trash.trash(try folder.write("one", to: "Own/Note.md")))
        try FileManager.default.removeItem(at: waiting.deletingLastPathComponent())

        trash.purgeExpired()
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.directory.path).isEmpty)
    }

    @Test
    func purgingRemovesWhatIsLeftOfAnItemPutBackWhoseRecordCantBeRead() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let waiting = try #require(try trash.trash(try folder.write("one", to: "Own/Note.md")))
        let record = waiting.deletingLastPathComponent().appendingPathExtension("json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: record.path)
        try FileManager.default.moveItem(at: waiting, to: folder.url.appendingPathComponent("Own/Note.md"))

        trash.purgeExpired()
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.directory.path).isEmpty)
    }

    private func recentlyDeleted(in folder: TemporaryFolder, provider: (any FileTrashing)?, now: Date = Date()) -> RecentlyDeletedTrash {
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

extension RecentlyDeletedTrashTests {
    @Test
    func aNoteWaitsAsOneItemWithItsImagesAndRestoresWithThem() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let note = try folder.write("![](assets/deep/own.png)", to: "Own/Trip/plan.md")
        let own = try folder.write("own", to: "Own/Trip/assets/deep/own.png")

        try FileOperations(trash: trash).moveToTrash(note, root: folder.url.appendingPathComponent("Own"), unsaved: [])
        let item = try #require(trash.items().first)
        #expect(trash.items().count == 1)
        #expect(item.name == "plan.md")
        #expect(FileManager.default.fileExists(atPath: item.url.deletingLastPathComponent().appendingPathComponent("assets/deep/own.png").path))
        #expect(!FileManager.default.fileExists(atPath: note.deletingLastPathComponent().appendingPathComponent("assets").path))

        let restored = try trash.restore(item)
        #expect(restored.url.path == note.path)
        #expect(restored.companions.map(\.path) == [own.path])
        #expect(try contents(of: own) == "own")
        #expect(trash.items().isEmpty)
    }

    @Test
    func aNotePutBackWithItsImagesNoLongerLists() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let files = FileOperations(trash: trash)
        let note = try folder.write("![](assets/own.png)", to: "Own/Note.md")
        try folder.write("own", to: "Own/assets/own.png")

        let trashed = try #require(try files.moveToTrash(note, root: folder.url.appendingPathComponent("Own"), unsaved: []))
        try files.putBack(trashed, to: note)
        // Its emptied `assets` folder stays: the lookup by name mustn't take it for the item.
        #expect(trash.items().isEmpty)

        trash.purgeExpired()
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.directory.path).isEmpty)
    }

    @Test
    func aNoteOutsideItsOwnRootGoesToTheProviderWithItsImages() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let provider = DirectoryTrash(directory: folder.url.appendingPathComponent("Provider"))
        let files = FileOperations(trash: recentlyDeleted(in: folder, provider: provider))
        let note = try folder.write("![](assets/own.png)", to: "Picked/Note.md")
        let own = try folder.write("own", to: "Picked/assets/own.png")

        let trashed = try #require(try files.moveToTrash(note, root: folder.url.appendingPathComponent("Picked"), unsaved: []))
        #expect(trashed.url.path.hasPrefix(provider.directory.path))
        #expect(!FileManager.default.fileExists(atPath: own.path))
        #expect(try files.putBack(trashed, to: note).companions.map(\.path) == [own.path])
    }

    @Test
    func aFolderAnotherItemWaitsToGoBackIntoStaysWhenANoteEmptiesIt() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        let old = try folder.write("old", to: "Own/Trip/assets/old.md")
        try trash.trash(old)
        let note = try folder.write("![](assets/own.png)", to: "Own/Trip/plan.md")
        try folder.write("own", to: "Own/Trip/assets/own.png")

        try FileOperations(trash: trash).moveToTrash(note, root: folder.url.appendingPathComponent("Own"), unsaved: [])
        try trash.restore(try #require(trash.items().first { $0.name == "old.md" }))
        #expect(try contents(of: old) == "old")
    }

    @Test
    func anItemFromBeforeCompanionsStillLists() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, provider: RefusingTrash())
        try trash.trash(try folder.write("one", to: "Own/Note.md"))
        let record = try #require(try FileManager.default.contentsOfDirectory(at: trash.directory, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "json" })
        var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: record)) as? [String: Any])
        object["name"] = nil
        object["companions"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: record)

        trash.purgeExpired()
        #expect(trash.items().map(\.name) == ["Note.md"])
    }
}
