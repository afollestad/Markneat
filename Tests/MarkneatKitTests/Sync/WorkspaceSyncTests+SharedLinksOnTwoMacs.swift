import Foundation
import Testing

@testable import MarkneatKit

/// Which files join a share as both of this account's Macs change the note, its share, or its workspace.
extension WorkspaceSyncTests {
    /// Sharing saves the version another person wrote again, as this account's own. `isRenamed`: the file, and the link with
    /// it; otherwise the note is shared anew from here, while another note shows the file too.
    @Test(arguments: [true, false])
    func aLinkInANoteMyOtherMacSharedAgainStaysOut(isRenamed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        try macA.write("![](Taxes.pdf)\n", "Diary.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        await macB.sync()
        await macB.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macB.sync()
        _ = try await share("Plan.md", from: macB)
        await settle()
        #expect(cloud.record(root)?.shareName != nil)

        if isRenamed {
            try macA.move("Taxes.pdf", to: "Taxes 2026.pdf")
            try macA.write("# Plan\n\n![](Taxes%202026.pdf)\n", "Plan.md")
        } else {
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await settle()
            _ = try await shareFromMacA("Plan.md")
        }
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The move copies the file, which another note shows too, and to a free name, so it writes a link of its own.
    @Test(arguments: [true, false])
    func aCopyAMoveMakesOfAnotherPersonsPickStaysOutOfTheNextShare(movesOnOtherMac: Bool) async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Trips/photo.png")
        try macA.write("![](photo.png)\n", "Trips/Diary.md")
        try macA.write("another", "Work/photo.png")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        try participantWrites("# Plan\n\n![](photo.png)\n", "Trips/Plan.md")
        await settle()

        try moveInMarkneat("Trips/Plan.md", to: "Work", on: movesOnOtherMac ? macB : macA)
        await settle()
        #expect(cloud.fileID("Work/photo-2.png") != nil)
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await shareFromMacA("Work/Plan.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// Mac B merges a workspace set up again, whose note Mac A shares. `isScannedFirst`: Mac B compares it before any of it
    /// arrives, as offline.
    @Test(arguments: [true, false])
    func aPictureAddedAsAWorkspaceMergesJoins(isScannedFirst: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        _ = cloud.deleteZone(.workspace(.notes))
        cloud.tick(60)
        await settle()
        await macA.sync.syncAgain(.notes)
        await macA.sync()
        let root = try await shareFromMacA("Plan.md")

        macB.transport.failsFetch = isScannedFirst
        await macB.sync.syncAgain(.notes)
        try macB.write("map", "map.png")
        try macB.write("# Plan\n\n![](map.png)\n", "Plan.md")
        await macB.sync()
        macB.transport.failsFetch = false
        await settle()

        #expect(cloud.files(in: .notes)["Plan.md"] == "# Plan\n\n![](map.png)\n")
        #expect(cloud.fileID("Plan.md") == root)
        #expect(pathsInShare(of: root) == ["map.png"])
    }

    /// The person's own copy of what someone else named, under its own link.
    @Test(arguments: [true, false])
    func aReplacementPutBackJoinsAgain(onOtherMac: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](map.png)\n", "Plan.md")
        await settle()
        try macA.write("map", "assets/map.png")
        try macA.write("![](assets/map.png)\n", "Plan.md")
        await settle()
        let old = try #require(cloud.fileID("assets/map.png"))
        let mac = onOtherMac ? macB : macA

        let trashed = try await trash("assets/map.png", on: mac)
        await settle()
        try putBack(trashed, "assets/map.png", on: mac)
        await settle()

        #expect(cloud.fileID("assets/map.png") != old)
        #expect(pathsInShare(of: root) == ["assets/map.png"])
    }

    /// Mac A sees it only under its new record and name, and is the one to share the note again.
    @Test
    func aFileAnotherPersonNamedStaysOutOnceMyOtherMacPutsItBackAndRenamesIt() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()

        try putBack(await trash("Taxes.pdf", on: macB), "Taxes.pdf", on: macB)
        await macB.sync()
        await macB.sync()
        try macB.move("Taxes.pdf", to: "Taxes 2026.pdf")
        try macB.write("![](Taxes%202026.pdf)\n", "Plan.md")
        await macB.sync()
        await macB.sync()
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The note is back first, and shared again, so its link leads nowhere as that begins.
    @Test(arguments: [true, false], [true, false])
    func aFileAnotherPersonNamedStaysOutWhenPutBackAfterItsNoteIsShared(goesFirst: Bool, onOtherMac: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        _ = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        let mac: SyncTestMac = onOtherMac ? macB : macA
        var trashed: [String: URL] = [:]
        for path in goesFirst ? ["Taxes.pdf", "Plan.md"] : ["Plan.md", "Taxes.pdf"] {
            trashed[path] = try await trash(path, on: mac)
            await settle()
        }

        try putBack(#require(trashed["Plan.md"]), "Plan.md", on: mac)
        await settle()
        let root = try await share("Plan.md", from: mac)
        await settle()
        try putBack(#require(trashed["Taxes.pdf"]), "Taxes.pdf", on: mac)
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.fileID("Taxes.pdf") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// Mac B adds a picture to the note Mac A shares, and is away once it joined.
    private func shareWithAPictureFromMacB() async throws -> SyncRecordID {
        try macA.write("# Plan\n", "Trips/Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        await settle()
        try macB.write("map", "Trips/assets/image.png")
        try macB.write("![](assets/image.png)\n", "Trips/Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["Trips/assets/image.png"])
        return root
    }

    private func syncMacA() async {
        for _ in 0..<3 {
            await macA.sync()
        }
    }

    /// `withNote`: the note goes too, which ends its share, and both are shared again.
    @Test(arguments: [true, false])
    func aPictureFromMyOtherMacPutBackJoinsAgain(withNote: Bool) async throws {
        let root = try await shareWithAPictureFromMacB()
        let note = withNote ? try await trash("Trips/Plan.md", on: macA) : nil
        let picture = try await trash("Trips/assets/image.png", on: macA)
        #expect(cloud.fileID("Trips/assets/image.png") == nil)

        if let note {
            try putBack(note, "Trips/Plan.md", on: macA)
        }
        try putBack(picture, "Trips/assets/image.png", on: macA)
        await syncMacA()
        let now = withNote ? try await shareFromMacA("Trips/Plan.md") : root
        await syncMacA()

        #expect(pathsInShare(of: now) == ["Trips/assets/image.png"])
        await settle()
        #expect(pathsInShare(of: now) == ["Trips/assets/image.png"])
    }

    @Test
    func aCopyAMoveMakesOfAPictureFromMyOtherMacJoins() async throws {
        let root = try await shareWithAPictureFromMacB()
        try macA.write("![](assets/image.png)\n", "Trips/Diary.md")
        try macA.write("Other\n", "Work/Other.md")
        await syncMacA()

        try moveInMarkneat("Trips/Plan.md", to: "Work")
        await syncMacA()

        #expect(pathsInShare(of: root) == ["Trips/assets/image.png", "Work/assets/image.png"])
    }

    /// Mac B quit before the picture joined, and may never sync again.
    @Test(arguments: [true, false])
    func aPictureMyOtherMacAddedJoinsAShareThatBeginsHere(knowsLastEnded: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macB.write("map", "map.png")
        try macB.write("![](map.png)\n", "Plan.md")
        await macB.sync()
        cloud.restamp(try #require(cloud.fileID("map.png"))) { $0.parent = nil }
        await syncMacA()
        #expect(parent(of: "map.png") == nil)
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        if knowsLastEnded {
            await syncMacA()
        }

        _ = try await shareFromMacA("Plan.md")
        await syncMacA()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(parent(of: "map.png") == root.name)
    }

    /// Mac B, where the link was added, may not sync for a while.
    @Test
    func aPictureReplacedOnMyOtherMacJoinsFromThere() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macB.write("map", "map.png")
        try macB.write("![](map.png)\n", "Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["map.png"])

        _ = try await trash("map.png", on: macA)
        #expect(pathsInShare(of: root).isEmpty)
        try macA.write("newer map", "map.png")
        await syncMacA()

        #expect(pathsInShare(of: root) == ["map.png"])
    }

    /// Their notes' pictures get the same names, and Mac B's link came before its picture.
    @Test
    func aFileAddedHereWhereMyOtherMacsNewLinkLeadsWaitsForThatMac() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macB.write("![](image.png)\n", "Plan.md")
        await macB.sync()
        await macA.sync()
        #expect(macA.read("Plan.md") == "![](image.png)\n")

        try macA.write("private", "image.png")
        await macA.sync.reconcile(.notes)
        await syncMacA()

        #expect(cloud.fileID("image.png") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The note was moved in Finder to where another file has the picture's name, and Mac B, where the link was added, didn't
    /// see it yet.
    @Test
    func aFileMyOtherMacsLinkLeadsToSinceAMoveWaitsForThatMac() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Work/map.png")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        await settle()
        try macB.write("map", "Trips/map.png")
        try macB.write("![](map.png)\n", "Trips/Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["Trips/map.png"])

        try macA.move("Trips/Plan.md", to: "Work/Plan.md")
        await syncMacA()

        #expect(cloud.fileID("Work/Plan.md") == root)
        #expect(pathsInShare(of: root) == ["Trips/map.png"])
    }

    @Test
    func aPrivatePictureJustMovedStaysOutAsMyOtherMacMovesTheNoteBesideIt() async throws {
        try macA.write("map", "Trip/image.png")
        try macA.write("![](image.png)\n", "Trip/Plan.md")
        try macA.write("x\n", "Tour/x.md")
        try macA.write("private", "Work/image.png")
        await syncBoth()
        let root = try await share("Trip/Plan.md", from: macA)
        await settle()
        try macB.move("Trip/Plan.md", to: "Tour/Plan.md")
        try macB.write("Edited\n\n![](image.png)\n", "Tour/Plan.md")
        await macB.sync()
        await macB.sync()
        try macA.move("Work/image.png", to: "Tour/image.png")
        let folder = macA.folder()
        macA.sync.itemMoved(from: folder.appendingPathComponent("Work/image.png"), to: folder.appendingPathComponent("Tour/image.png"))
        // What arrived applies before this Mac compares the workspace.
        await macA.sync.syncNow()
        await settle()

        #expect(macA.read("Tour/image.png") == "private")
        #expect(!isInShare("private", of: root))
    }
}
