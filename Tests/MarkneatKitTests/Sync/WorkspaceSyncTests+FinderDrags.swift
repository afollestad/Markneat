import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The sidebar's drags to and from Finder in a synced workspace: a drop from Finder goes through `AssetAwareMover` as a
/// move from another workspace does, and a drag out is Finder's own move or copy out of the workspace's folder.
extension WorkspaceSyncTests {
    /// A note dropped in from Finder, a copy of its image beside it, reaches the other Mac once.
    @Test(arguments: [AssetAwareMover.Mode.move, .copy])
    func aNoteDroppedInFromFinderGoesUpOnce(mode: AssetAwareMover.Mode) async throws {
        await syncBoth()
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let note = try outside.write("![p](p.png)\n", to: "Trip.md")
        _ = try outside.write("png", to: "p.png")

        let request = AssetAwareMover.Request(item: note, folder: macA.folder(), mode: mode, crossesWorkspaces: true)
        _ = try AssetAwareMover.transfer(request)
        await syncBoth()
        await syncBoth()

        let landed = try #require(macA.files()["Trip.md"])
        #expect(macB.files()["Trip.md"] == landed)
        #expect(macB.files() == macA.files(), "The image's copy too")
        #expect(cloud.files(in: .notes).keys.filter { $0.hasSuffix("Trip.md") }.count == 1)
        #expect(FileManager.default.fileExists(atPath: note.path) == (mode == .copy))
    }

    /// A note Finder moves out of the workspace's folder, as a drag out does, goes from the other Mac too, to its Trash;
    /// one Finder copies out stays on both.
    @Test(arguments: [false, true])
    func aNoteDraggedOutGoesEverywhereOnlyWhenItMoved(copied: Bool) async throws {
        let note = try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let landing = outside.url.appendingPathComponent("Trip.md")

        if copied {
            try FileManager.default.copyItem(at: note, to: landing)
        } else {
            try FileManager.default.moveItem(at: note, to: landing)
        }
        await syncBoth()
        await syncBoth()

        #expect(try contents(of: landing) == "# Trip\n")
        #expect(macA.files()["Trip.md"] == (copied ? "# Trip\n" : nil))
        #expect(macB.files()["Trip.md"] == (copied ? "# Trip\n" : nil))
        #expect(macB.trashed == (copied ? [] : ["Trip.md"]))
    }
}
