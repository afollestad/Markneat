import Foundation
import Testing

@testable import MarkneatKit

/// A folder linked in from outside the workspace, which sync lists nothing of, where another Mac has one of its own.
extension WorkspaceSyncTests {
    /// `out` in Mac A's workspace, leading to the empty folder returned.
    private func linkOut() throws -> URL {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("Outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: macA.folder().appendingPathComponent("out"), withDestinationURL: outside)
        return outside
    }

    private func expectSyncGoesOn() async throws {
        try macB.write("more\n", "Later.md")
        try macA.write("mine\n", "Mine.md")
        await settle()
        #expect(macA.read("Later.md") == "more\n")
        #expect(macB.read("Mine.md") == "mine\n")
    }

    @Test
    func aFileSomeoneElseAddsGoesNowhereALinkLeads() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let outside = try linkOut()
        defer { try? FileManager.default.removeItem(at: outside) }

        participantAdds("theirs", at: "out/theirs.png", to: root)
        await settle()

        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(macA.read("out 2/theirs.png") == "theirs")
        #expect(macB.read("out 2/theirs.png") == "theirs")
        try await expectSyncGoesOn()
    }

    @Test
    func aNoteAnotherMacMovesGoesNowhereALinkLeads() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let outside = try linkOut()
        defer { try? FileManager.default.removeItem(at: outside) }

        try FileManager.default.createDirectory(at: macB.folder().appendingPathComponent("out"), withIntermediateDirectories: true)
        try macB.move("Plan.md", to: "out/Plan.md")
        await settle()

        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(macA.read("out 2/Plan.md") == "# Plan\n")
        #expect(macB.read("out 2/Plan.md") == "# Plan\n")
        try await expectSyncGoesOn()
    }

    /// Taken for the other Mac's or moved where the link leads, they'd count as deleted here, and go on every Mac.
    @Test
    func aFolderAnotherMacHasAtALinksNameGoesBesideIt() async throws {
        try macA.write("# Trip\n", "Trip/Trip.md")
        await settle()
        let outside = try linkOut()
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("same\n".utf8).write(to: outside.appendingPathComponent("New.md"))

        try macB.write("same\n", "out/New.md")
        try macB.move("Trip", to: "out/Trip")
        await settle()

        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path) == ["New.md"])
        for mac in [macA, macB] {
            #expect(mac.read("out 2/New.md") == "same\n")
            #expect(mac.read("out 2/Trip/Trip.md") == "# Trip\n")
        }
        try await expectSyncGoesOn()
    }

    @Test(arguments: ["Home", "gone"])
    func aFolderMovedIntoALinksNameEndsUpAlikeOnBothMacs(destination: String) async throws {
        try macA.write("y\n", "Y/a.md")
        try macA.write("home\n", "Home/h.md")
        await settle()
        let link = macA.folder().appendingPathComponent("out")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: destination)

        try FileManager.default.createDirectory(at: macB.folder().appendingPathComponent("out"), withIntermediateDirectories: true)
        try macB.move("Y", to: "out/Y")
        await macB.sync()
        await settle()

        #expect(macA.read("out 2/Y/a.md") == "y\n")
        #expect(macB.read("out 2/Y/a.md") == "y\n")
        #expect(macA.sync.issues.isEmpty)
    }

    /// Whichever of the two folders' record IDs is the lesser.
    @Test(arguments: 0..<6)
    func aFolderTakesTheNameOfOneMovedIntoALinksName(_: Int) async throws {
        try macA.write("old\n", "Trip/a.md")
        try macA.write("new\n", "Trip 2/b.md")
        await settle()
        let outside = try linkOut()
        defer { try? FileManager.default.removeItem(at: outside) }

        try FileManager.default.createDirectory(at: macB.folder().appendingPathComponent("out"), withIntermediateDirectories: true)
        try macB.move("Trip", to: "out/Trip")
        await macB.sync()
        try macB.move("Trip 2", to: "Trip")
        await macB.sync()
        await settle()

        for mac in [macA, macB] {
            #expect(mac.files().filter { $0.key != WelcomeTemplate.fileName } == ["out 2/Trip/a.md": "old\n", "Trip/b.md": "new\n"])
            #expect(mac.folders() == ["out 2", "out 2/Trip", "Trip"])
        }
    }

    @Test
    func aFolderInOneMadeAgainGoesNoneOfTheWayWithTheLinkThatLeft() async throws {
        try macA.write("old\n", "Project/old.md")
        await syncBoth()
        try FileManager.default.createSymbolicLink(
            atPath: macA.folder().appendingPathComponent("Project/assets").path, withDestinationPath: "/Volumes/Gone"
        )

        try macB.move("Project", to: "Archive")
        await macB.sync()
        try macB.write("pic", "Project/assets/pic.png")
        await macB.sync()
        await settle()

        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == ["Archive/old.md": "old\n", "Project/assets/pic.png": "pic"])
        #expect(macB.files() == macA.files())
    }

    @Test
    func aFolderGivenALinksNameAgainKeepsTheOneBesideIt() async throws {
        let outside = try linkOut()
        defer { try? FileManager.default.removeItem(at: outside) }
        try macB.write("x\n", "out/x.md")
        await settle()
        try macB.move("out 2", to: "out")
        await settle()

        #expect(macA.read("out 2/x.md") == "x\n")
        #expect(macB.read("out 2/x.md") == "x\n")
    }

    /// In the link's place, it would send what's typed there next to the people of the share.
    @Test
    func aFileSomeoneElseAddsLeavesALinkOfItsNameAlone() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("Outside-\(UUID().uuidString).md")
        try Data("mine\n".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let link = macA.folder().appendingPathComponent("Diary.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        participantAdds("theirs\n", at: "Diary.md", to: root)
        await settle()

        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == outside.path)
        #expect(macA.read("Diary 2.md") == "theirs\n")
    }

    /// With Markneat closed, the workspace's folder moved elsewhere and a link left in its place.
    @Test
    func aWorkspaceFolderThatIsALinkTakesWhatArrives() throws {
        try macA.write("x\n", "Trip/x.md")
        let folder = macA.folder()
        let moved = folder.deletingLastPathComponent().appendingPathComponent("Moved", isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: moved)

        #expect(SyncFileWriter.onDisk("trip/X.md", in: folder) == "Trip/x.md")
        #expect(SyncFileWriter.onDisk("Trip/new.md", in: folder) == "Trip/new.md")
    }
}
