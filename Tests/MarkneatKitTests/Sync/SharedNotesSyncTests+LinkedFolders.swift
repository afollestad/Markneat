import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A shared note's folder here that the person replaced with a link to one of their own.
extension SharedNotesSyncTests {
    /// `own`: what the folder it leads to holds under the picture's name; `nil` for the folder itself, moved.
    @Test(arguments: ["my map", nil] as [String?], ["left", "ended", "picture removed"])
    func anEndingShareTrashesNothingPastALink(own: String?, how: String) async throws {
        let root = try await share(["Plan.md": "![Map](assets/map.png)\n", "assets/map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let folder = macP.folder().appendingPathComponent("assets", isDirectory: true)
        let target = elsewhere.url.appendingPathComponent("pics", isDirectory: true)
        if let own {
            try elsewhere.write(own, to: "pics/map.png")
            try FileManager.default.removeItem(at: folder)
        } else {
            try FileManager.default.moveItem(at: folder, to: target)
        }
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: target)
        _ = await world.settle()

        switch how {
        case "left":
            #expect(macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md")))
        case "ended":
            try owner.stopSharing(#require(owner.record(root)?.shareName))
        default:
            let macA = try world.mac("Mac A")
            try macA.write("# Plan\n", "Plan.md")
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("assets/map.png"))
        }
        _ = await world.settle()
        #expect(try String(contentsOf: target.appendingPathComponent("map.png"), encoding: .utf8) == own ?? "map")
    }

    @Test
    func anUnsentEditSendsNothingPastALink() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        try await share(permission: .readWrite)
        let folder = macP.folder().appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: folder)
        #expect(await world.settle())
        macP.transport.failsFetch = true
        macP.sharedTransport?.failsFetch = true
        macP.sharedTransport?.failsSaves = "Offline"
        try macP.write("# Plan\nedit\n", "out/Plan.md")
        await macP.sync()
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        try elsewhere.write("mine\n", to: "Plan.md")
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere.url)
        await macP.sync()

        macP.sharedTransport?.failsSaves = nil
        await macP.sync.shared?.send(retryingFailures: true)
        #expect(!owner.records.values.contains { $0.content?.data() == Data("mine\n".utf8) })
    }
}
