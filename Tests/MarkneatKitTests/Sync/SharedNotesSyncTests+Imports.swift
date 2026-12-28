import Foundation
import Testing

@testable import MarkneatKit

extension SharedNotesSyncTests {
    @Test
    func anImageBroughtIntoASharedNoteJoinsItsShare() async throws {
        let root = try await share(["Trip/Plan.md": "# Plan\n"], note: "Trip/Plan.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        let image = try bringImage(into: "Plan.md", on: macP)
        try macP.write("# Plan\n![](\(image))\n", "Plan.md")

        #expect(await world.settle())

        let id = try #require(owner.fileID("Trip/\(image)"))
        #expect(owner.record(id)?.parent == root.name)
        #expect(try world.mac("Mac A").read("Trip/\(image)") == "png")
        #expect(macP.claimedPaths() == ["Plan.md", image])
        #expect(macP.cloud.fileID(image) == nil, "Not this account's own")
        expectNoViolations()
    }

    @Test
    func aFileBesideASharedNoteButOutOfItsShareIsCopiedIntoIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let photo = try macP.write("photo", "photo.png")
        let note = macP.folder().appendingPathComponent("Plan.md")
        let claim = try #require(macP.sync.assetClaim(for: note))

        #expect(try AssetImporter.importFile(macP.folder().appendingPathComponent("map.png"), into: macP.folder(), claim: claim).source == "map.png")
        let copied = try AssetImporter.importFile(photo, into: macP.folder(), claim: claim).source
        #expect(copied.hasPrefix("assets/photo-"))
        #expect(await world.settle())

        #expect(try world.mac("Mac A").read(copied) == "photo")
        #expect(macP.cloud.fileID("photo.png") != nil, "The original stays this account's own")
        expectNoViolations()
    }

    /// The compare comes before the file is there, or while it's written.
    @Test(arguments: [false, true])
    func aCompareWhileTheImageIsWrittenKeepsItsClaim(_ partlyWritten: Bool) async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let claim = try #require(macP.sync.assetClaim(for: macP.folder().appendingPathComponent("Plan.md")))
        let image = macP.folder().appendingPathComponent("assets/image-late.png")
        claim.claim(image)
        if partlyWritten {
            try macP.write("pn", "assets/image-late.png")
        }
        await macP.sync()
        try macP.write("png", "assets/image-late.png")
        claim.settle(image)

        #expect(await world.settle())

        #expect(try world.mac("Mac A").read("assets/image-late.png") == "png")
        #expect(macP.cloud.fileID("assets/image-late.png") == nil)
        expectNoViolations()
    }

    @Test
    func anImageWrittenWhileTheFolderIsListedKeepsItsClaim() async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let listed = try #require(WorkspaceScanner.scan(macP.folder(), known: macP.sync.knownFiles(in: .workspace(.notes))))
        let image = try bringImage(into: "Plan.md", on: macP)
        macP.sync.applyScan(listed, in: .workspace(.notes))

        #expect(await world.settle())

        #expect(try world.mac("Mac A").read(image) == "png")
        #expect(macP.cloud.fileID(image) == nil)
        expectNoViolations()
    }

    @Test
    func theFolderMadeForAnImageStillCopyingStaysOutOfThisAccountsOwn() async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let claim = try #require(macP.sync.assetClaim(for: macP.folder().appendingPathComponent("Plan.md")))
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("assets"), withIntermediateDirectories: true)
        let image = macP.folder().appendingPathComponent("assets/image-slow.png")
        claim.claim(image)
        await macP.sync()
        try macP.write("png", "assets/image-slow.png")
        claim.settle(image)

        #expect(await world.settle())

        #expect(!macP.cloud.folders(in: .notes).contains("assets"))
        #expect(try world.mac("Mac A").read("assets/image-slow.png") == "png")
        expectNoViolations()
    }

    @Test
    func anImportTakenBackLeavesNothingClaimed() async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let claim = try #require(macP.sync.assetClaim(for: macP.folder().appendingPathComponent("Plan.md")))
        let imported = try AssetImporter.importData(Data("png".utf8), named: "image", pathExtension: "png", into: macP.folder(), claim: claim)
        await macP.sync.reconcile(.notes)
        AssetImporter.discard([imported])

        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md"])
        #expect(owner.fileID(imported.source) == nil)
        // Put back at its path, a file is the person's own.
        try macP.write("again", imported.source)
        #expect(await world.settle())
        #expect(macP.cloud.fileID(imported.source) != nil)
        expectNoViolations()
    }

    @Test
    func anImageTheShareRefusesStaysThisAccountsOwn() async throws {
        try await share(permission: .readOnly)
        let macP = try world.mac("Mac P")
        let image = try bringImage(into: "Plan.md", on: macP)

        #expect(await world.settle())

        #expect(owner.fileID(image) == nil)
        #expect(macP.claimedPaths() == ["Plan.md"])
        #expect(macP.cloud.fileID(image) != nil)
        #expect(macP.read(image) == "png")
        expectNoViolations()
    }

    @Test
    func anImageNotYetSentOutlastsAWholeFetchAndARelaunch() async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let image = try bringImage(into: "Plan.md", on: macP)
        await macP.sync.reconcile(.notes)
        macP.sync.shared?.requestRefetch()
        await macP.sync.shared?.fetch(placing: false)
        await macP.restart()

        #expect(await world.settle())

        #expect(try world.mac("Mac A").read(image) == "png")
        #expect(macP.read(image) == "png")
        #expect(macP.cloud.fileID(image) == nil)
        expectNoViolations()
    }

    /// Pastes an image into the shared note at `note` on `mac`; its source.
    private func bringImage(into note: String, on mac: SyncTestMac) throws -> String {
        let document = mac.folder().appendingPathComponent(note)
        let claim = try #require(mac.sync.assetClaim(for: document))
        let directory = document.deletingLastPathComponent()
        return try AssetImporter.importData(Data("png".utf8), named: "image", pathExtension: "png", into: directory, claim: claim).source
    }

    /// The note it came with shows it no more, so nothing else here does.
    @Test
    func aNoteShowingAnothersPictureIsSharedWithACopyOfIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("![Map](map.png)\n", "Own.md")
        #expect(await world.settle())
        try world.mac("Mac A").write("# No map\n", "Plan.md")
        #expect(await world.settle())

        var told: [String] = []
        _ = try await macP.sync.shareNote(
            at: "Own.md", in: .notes, unsavedNotes: [], rewrites: macP.rewrites, leftOut: { told += $0 },
            through: { try #require(macP.cloud.share($0.root, as: $0.newShare)) }
        )
        #expect(await world.settle())

        let own = try #require(macP.cloud.fileID("Own.md", in: .notes))
        #expect(macP.cloud.records.values.filter { $0.parent == own.name }.count == 1)
        #expect(macP.read("Own.md") == "![Map](assets/map.png)\n")
        #expect(told.isEmpty)
    }
}
