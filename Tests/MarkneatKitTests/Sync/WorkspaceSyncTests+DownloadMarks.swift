import Foundation
import Testing

@testable import MarkneatKit

/// Which files `SyncMachine.marksDownload` hears of.
extension WorkspaceSyncTests {
    @Test
    func onlyFilesSomeoneElseSavedAreMarkedAsDownloads() async throws {
        var marked: [String] = []
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        try macA.write("mine", "mine.png")
        try macA.write("![](mine.png)\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        #expect(macB.read("mine.png") == "mine")
        #expect(marked.isEmpty)

        participantAdds("theirs", at: "theirs.terminal", to: root)
        participantAdds("# Theirs\n", at: "Theirs.md", to: root)
        try participantSaves(Data("![](theirs.terminal)\n".utf8), as: root)
        try participantSaves(Data("changed".utf8), as: #require(cloud.fileID("mine.png")))
        await settle()

        #expect(macB.read("theirs.terminal") == "theirs")
        #expect(macB.read("mine.png") == "changed")
        #expect(marked.sorted() == ["mine.png", "theirs.terminal"])
    }

    /// Edited here too, theirs goes at the name or beside it.
    @Test
    func aConflictCopyOfMyOwnVersionIsntMarked() async throws {
        var marked: [String] = []
        try macA.write("old", "a.png")
        try macA.write("![](a.png)\n", "Plan.md")
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        try macB.write("mine", "a.png")
        try participantSaves(Data("theirs".utf8), as: #require(cloud.fileID("a.png")))
        await settle()

        let theirs = macB.files().filter { $0.value == "theirs" }.map(\.key)
        #expect(macB.files().values.contains("mine"))
        #expect(!theirs.isEmpty && Set(marked) == Set(theirs))
    }

    /// Put beside a file of the account's own by Mac A, which saves it again, before Mac B hears of it.
    @Test
    func aFileSomeoneElseAddedIsMarkedAfterMyOtherDeviceMovedIt() async throws {
        var marked: [String] = []
        try macA.write("# Plan\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        try macA.write("mine", "map.terminal")
        participantAdds("theirs", at: "map.terminal", to: root)
        for _ in 0..<4 {
            await macA.sync()
        }
        let moved = try #require(macA.files().first { $0.value == "theirs" }?.key)
        try #require(moved != "map.terminal" && cloud.fileID(moved) != nil)
        await settle()
        #expect(macB.read(moved) == "theirs" && macB.read("map.terminal") == "mine")
        #expect(marked == [moved])
    }

    @Test
    func aPackageSomeoneElseSentIsMarkedWhole() async throws {
        var marked: [String] = []
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        try macA.write("# Plan\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("<plist/>", at: "Tools/Tool.app/Contents/Info.plist", to: root)
        await settle()
        #expect(macB.read("Tools/Tool.app/Contents/Info.plist") == "<plist/>")
        #expect(marked == ["Info.plist", "Tool.app"])
    }

    /// Mac A sends the folders as its own, which Mac B then makes ahead of the file.
    @Test
    func aPackageSomeoneElseSentIsMarkedWhereItsFoldersComeFirst() async throws {
        var marked: [String] = []
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        try macA.write("# Plan\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        participantAdds("<plist/>", at: "Tools/Tool.app/Contents/Info.plist", to: root)
        for _ in 0..<4 {
            await macA.sync()
        }
        try #require(cloud.folders(in: .notes).contains("Tools/Tool.app"))
        await settle()
        #expect(marked == ["Info.plist", "Tool.app"])
    }

    @Test(arguments: ["Tool.md", "Tool.html"])
    func aFileSomeoneElseRenamedToAnotherTypeIsMarkedAnew(_ name: String) async throws {
        var marked: [String] = []
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        try macA.write("# Plan\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("<plist/>", at: name, to: root)
        await settle()
        #expect(marked == (name == "Tool.md" ? [] : [name]))
        marked = []

        let content = Data("<plist/>".utf8)
        let renamed = SyncPayloads.File(path: "Tool.terminal", digest: SyncDigest.of(content), size: content.count)
        try cloud.restamp(#require(cloud.fileID(name))) { record in
            record.payload = SyncPayloads.encode(renamed)
            record.modifiedBy = .account("someone")
        }
        await settle()
        #expect(macB.read("Tool.terminal") == "<plist/>")
        #expect(marked == ["Tool.terminal"])
    }

    /// Marked as macOS marks one the person let open since.
    @Test
    func aMarkStaysAsItWasThroughTheAccountsOwnChanges() async throws {
        let mark = "00c1;60000000;Safari;"
        var marked: [String] = []
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        try macA.write("one\n", "tool.command")
        await settle()
        let old = macB.folder().appendingPathComponent("tool.command")
        try #require(setxattr(old.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)

        try macA.write("one\ntwo\n", "tool.command")
        await settle()
        #expect(macB.read("tool.command") == "one\ntwo\n")
        #expect(Self.mark(of: old) == mark)

        try macA.move("tool.command", to: "run.command")
        await settle()
        #expect(Self.mark(of: macB.folder().appendingPathComponent("run.command")) == mark)
        #expect(marked.isEmpty)
    }

    /// Of the package, which the person may have let open, or which was never a download.
    @Test(arguments: [false, true])
    func aPackageStaysAsItWasThroughTheAccountsOwnRenameInIt(isTheirs: Bool) async throws {
        var marked: [String] = []
        if isTheirs {
            try macA.write("# Plan\n", "Plan.md")
            await settle()
            let root = try await shareFromMacA("Plan.md")
            participantAdds("doc", at: "Tool.workflow/Contents/document.wflow", to: root)
            participantAdds("icon", at: "Tool.workflow/Contents/icon.png", to: root)
            await settle()
        } else {
            try macA.write("doc", "Tool.workflow/Contents/document.wflow")
            try macA.write("icon", "Tool.workflow/Contents/icon.png")
        }
        await settle()
        macB.sync.marksDownload = { marked.append($0.lastPathComponent) }
        let icon = macB.folder().appendingPathComponent("Tool.workflow/Contents/icon.png")
        try #require(setxattr(icon.path, "com.apple.quarantine", "0081;00000000;;", 15, 0, 0) == 0)

        try macA.move("Tool.workflow/Contents/icon.png", to: "Tool.workflow/Contents/logo.png")
        await settle()
        #expect(macB.read("Tool.workflow/Contents/logo.png") == "icon")
        #expect(marked.isEmpty)
    }

    private static func mark(of url: URL) -> String? {
        var bytes = [UInt8](repeating: 0, count: 256)
        let count = getxattr(url.path, "com.apple.quarantine", &bytes, bytes.count, 0, 0)
        return count < 0 ? nil : String(bytes: bytes.prefix(count), encoding: .utf8)
    }
}
