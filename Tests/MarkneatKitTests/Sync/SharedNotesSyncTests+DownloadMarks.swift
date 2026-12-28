import Foundation
import Testing

@testable import MarkneatKit

/// Which files in a share `SyncMachine.marksDownload` hears of.
extension SharedNotesSyncTests {
    /// Mostly the owner's still, as an app that keeps the mark saved it here.
    @Test
    func aConflictCopyOfAMarkedFileIsMarked() async throws {
        try await share(["map.png": "map", "Plan.md": "![](map.png)\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        var marked: [String] = []
        macP.sync.marksDownload = { marked.append($0.lastPathComponent) }
        let file = try macP.write("mine", "map.png")
        let mark = Array("0081;00000000;;".utf8)
        try #require(setxattr(file.path, "com.apple.quarantine", mark, mark.count, 0, 0) == 0)
        try world.mac("Mac A").write("theirs", "map.png")
        #expect(await world.settle())
        #expect(macP.read("map (Conflict from Mac P).png") == "mine")
        #expect(Set(marked) == ["map.png", "map (Conflict from Mac P).png"])
    }

    /// Another of the account's devices saved it since, as its own.
    @Test
    func aConflictCopyOfAMarkedFileIsMarkedBesideMyOwnVersion() async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let mac = await world.addMac("Mac B", account: "owner")
        try mac.write("old", "map.png")
        #expect(await world.settle())
        var marked: [String] = []
        mac.sync.marksDownload = { marked.append($0.lastPathComponent) }
        let file = try mac.write("theirs, kept", "map.png")
        Self.mark(file)
        try macA.write("mine", "map.png")
        #expect(await world.settle())
        let copy = try #require(mac.files().keys.first { $0.hasPrefix("map (Conflict") })
        #expect(marked == [copy])
    }

    /// Into a folder made for it, as the owner adds a file whose name the person uses.
    @Test
    func aMarkedPackageMovedWithItsNoteIsMarkedThere() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        macP.sync.marksDownload = Self.mark
        addToShare("<plist/>", at: "Tool.app/Contents/Info.plist", of: root)
        #expect(await world.settle())
        let isMarked = { SyncFileWriter.isMarkedDownload(macP.folder().appendingPathComponent($0)) }
        #expect(isMarked("Tool.app"))
        try macP.write("mine", "map.png")
        addToShare("theirs", at: "map.png", of: root)
        #expect(await world.settle())
        #expect(isMarked("Plan/Tool.app") && !isMarked("map.png"))
    }

    @Test(arguments: ["Kit", "Kit.app"])
    func aPackageTheOwnerMakesByRenamingAFolderIsMarked(folder: String) async throws {
        try await share(["\(folder)/map.png": "map", "Plan.md": "![](\(folder)/map.png)\n"], permission: .readWrite) { macP, _ in
            macP.sync.marksDownload = Self.mark
        }
        let (macA, macP) = try (world.mac("Mac A"), world.mac("Mac P"))
        try macA.move(folder, to: "New.app")
        try macA.write("![](New.app/map.png)\n", "Plan.md")
        #expect(await world.settle())
        #expect(macP.read("New.app/map.png") == "map")
        #expect(SyncFileWriter.isMarkedDownload(macP.folder().appendingPathComponent("New.app")))
    }

    private static func mark(_ url: URL) {
        let mark = Array("0081;00000000;;".utf8)
        _ = setxattr(url.path, "com.apple.quarantine", mark, mark.count, 0, 0)
    }

    private func addToShare(_ text: String, at path: String, of root: SyncRecordID) {
        let file = SyncPayloads.File(path: path, digest: SyncDigest.of(Data(text.utf8)), size: text.utf8.count)
        owner.plant(SyncRecord(
            id: .make(.file, in: .workspace(.notes)), type: .file, payload: SyncPayloads.encode(file), content: .inline(Data(text.utf8)),
            schemaVersion: SyncPayloads.sharedSchemaVersion, parent: root.name
        ))
    }
}
