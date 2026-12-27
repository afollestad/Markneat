import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

extension WorkspaceSyncTests {
    @Test
    func aNoteWithALongNameReachesTheOtherMac() async throws {
        let name = String(repeating: "각", count: 80) + ".md"
        try macA.write("long\n", name)
        await syncBoth()

        #expect(macB.read(name) == "long\n")
        #expect(macB.sync.issues.isEmpty)
    }

    /// Written all the same, it couldn't be listed, and nothing in the workspace would sync again.
    @Test
    func aPathTooLongForThisDeviceHoldsNothingElseBack() async throws {
        await syncBoth()
        let folder = String(repeating: "漢", count: 160)
        let file = SyncPayloads.File(path: folder + "/" + folder + ".md", digest: SyncDigest.of(Data("long\n".utf8)), size: 5)
        cloud.plant(SyncRecord(
            id: .make(.file, in: .workspace(.notes)), type: .file, payload: SyncPayloads.encode(file), content: .inline(Data("long\n".utf8))
        ))
        await macB.sync()
        try macB.write("more\n", "Later.md")
        await syncBoth()

        #expect(macA.read("Later.md") == "more\n")
        #expect(macB.sync.issues.contains { $0.contains("couldn't save") })
    }

    @Test(arguments: ["\u{FE0F}Trip plans", "\u{200C}سلام دنیا", "\u{0E33} vowel", "\u{A0}\u{200C}سلام"], [false, true])
    func aNoteNamedAfterALineThatStartsWithAMarkArrivesInAFolder(line: String, typed: Bool) async throws {
        let trip = macA.folder().appendingPathComponent("Trip", isDirectory: true)
        try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
        let files = FileOperations(trash: macA.profile.trash)
        _ = try typed ? files.createNote(in: trip, text: "body\n", named: line) : files.createNote(in: trip, text: line + "\n")
        await syncBoth()
        let there = macB.files().keys.filter { $0.hasPrefix("Trip/") }
        #expect(there.count == 1)
        #expect(macA.files() == macB.files())
        #expect(macB.sync.issues.isEmpty)
    }

    /// Thai's "am", as an input slip leaves it.
    @Test
    func anImageNamedWithAMarkFirstArrives() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let image = folder.url.appendingPathComponent("\u{0E33}รูป.png")
        try Data("png".utf8).write(to: image)
        let imported = try AssetImporter.importFile(image, into: macA.folder())
        try macA.write("![](\(imported.source))\n", "Note.md")
        await syncBoth()
        #expect(macA.files() == macB.files())
        #expect(macB.sync.issues.isEmpty)
    }
}
