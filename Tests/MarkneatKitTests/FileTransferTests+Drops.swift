import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Transfers one drop of several items makes in turn (`AssetAwareMover.Request.earlier`).
extension FileTransferTests {
    /// A note moved after the folder of images it shows, which went first under a new name, points at them there; an
    /// image beside it that's still where it was is copied beside it as ever.
    @Test
    func aNoteMovedAfterItsImagesFolderPointsWhereItWent() throws {
        let source = try TemporaryFolder()
        let target = try TemporaryFolder()
        defer {
            source.cleanUp()
            target.cleanUp()
        }
        let note = try source.write("![p](assets/p.png)\n\n![s](shared.png)\n", to: "Trip.md")
        try source.write("trip", to: "assets/p.png")
        try source.write("shared", to: "shared.png")
        try target.write("other", to: "assets/p.png")
        let images = source.url.appendingPathComponent("assets")

        let folder = try AssetAwareMover.transfer(.init(item: images, folder: target.url, mode: .move, crossesWorkspaces: true))
        let outcome = try AssetAwareMover.transfer(.init(
            item: note, folder: target.url, mode: .move, crossesWorkspaces: true, earlier: [images: folder.destination]
        ))

        #expect(folder.destination.lastPathComponent == "assets 2")
        #expect(try contents(of: outcome.destination) == "![p](assets%202/p.png)\n\n![s](shared.png)\n")
        #expect(try contents(of: target.url.appendingPathComponent("assets 2/p.png")) == "trip")
        #expect(try contents(of: target.url.appendingPathComponent("shared.png")) == "shared")
        #expect(FileManager.default.fileExists(atPath: source.url.appendingPathComponent("shared.png").path), "Copied")
        #expect(try contents(of: target.url.appendingPathComponent("assets/p.png")) == "other")
    }
}
