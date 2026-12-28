import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// What a pasted picture is named beside a shared note that links a picture gone from there.
extension WorkspaceSyncTests {
    @Test(arguments: [false, true])
    func aPastedPictureStaysOutOfTheShareOfANoteThatStillLinksItsName(isTrashed: Bool) async throws {
        try macA.write("beach", "assets/image.png")
        try macA.write("# Plan\n\n![](assets/image.png)\n", "Plan.md")
        try macA.write("# Diary\n", "Diary.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        if isTrashed {
            try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("assets/image.png"))
        } else {
            try macB.move("assets/image.png", to: "assets/beach.png")
        }
        await settle()

        let diary = macA.folder().appendingPathComponent("Diary.md")
        let pasted = try AssetImporter.importData(
            Data("private".utf8), named: "image", pathExtension: "png", into: macA.folder(), claim: macA.sync.assetClaim(for: diary)
        )
        try macA.write("# Diary\n\n![](\(pasted.source))\n", "Diary.md")
        await settle()

        #expect(pasted.source == "assets/image-2.png")
        #expect(!contentsInShare(of: root).contains("private"))
        #expect(macB.read("assets/image-2.png") == "private")
    }

    /// `moved`: the shared note, moved in Finder, left its picture behind; otherwise the picture was renamed.
    @Test(arguments: [false, true])
    func aPictureComingAlongWithAMovedNoteStaysOutOfTheShareOfANoteThatStillLinksItsName(moved: Bool) async throws {
        let start = moved ? "Ideas" : "Trip"
        try macA.write("beach", start + "/image.png")
        try macA.write("![](image.png)\n", start + "/Plan.md")
        try macA.write("private", "Mine/image.png")
        try macA.write("![](image.png)\n", "Mine/Diary.md")
        await settle()
        let root = try await shareFromMacA(start + "/Plan.md")
        await settle()
        if moved {
            try macA.write("other", "Trip/Other.md")
            try macA.move("Ideas/Plan.md", to: "Trip/Plan.md")
        } else {
            try macA.move("Trip/image.png", to: "Trip/beach.png")
        }
        await settle()

        let (item, folder) = (macA.folder().appendingPathComponent("Mine/Diary.md"), macA.folder().appendingPathComponent("Trip"))
        var request = AssetAwareMover.Request(item: item, folder: folder, mode: .move, crossesWorkspaces: false, root: macA.folder())
        request.reserved = macA.sync.linkedNames(around: folder, besides: item)
        _ = try AssetAwareMover.transfer(request)
        await settle()

        #expect(macA.read("Trip/Diary.md") == "![](image-2.png)\n")
        #expect(!contentsInShare(of: root).contains("private"))
    }

    @Test
    func aSharedNoteMovedBackAtOnceKeepsItsPicturesName() async throws {
        try macA.write("beach", "Trip/image.png")
        try macA.write("![](image.png)\n", "Trip/Plan.md")
        await settle()
        _ = try await shareFromMacA("Trip/Plan.md")
        await settle()
        for (path, target) in [("Trip/Plan.md", ""), ("Plan.md", "Trip")] {
            let (item, folder) = (macA.folder().appendingPathComponent(path), WorkspacePaths.url(of: target, in: macA.folder()))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var request = AssetAwareMover.Request(item: item, folder: folder, mode: .move, crossesWorkspaces: false, root: macA.folder())
            request.reserved = macA.sync.linkedNames(around: folder, besides: item)
            let outcome = try AssetAwareMover.transfer(request)
            macA.sync.itemMoved(from: item, to: outcome.destination)
        }

        #expect(macA.read("Trip/Plan.md") == "![](image.png)\n")
        #expect(macA.read("Trip/image.png") == "beach")
    }

    /// Sharing copies a picture from above the note's folder beside it.
    @Test
    func aPictureCopiedToShareANoteStaysOutOfTheShareOfAnotherThatStillLinksItsName() async throws {
        try macA.write("beach", "Trip/assets/image.png")
        try macA.write("![](assets/image.png)\n", "Trip/Plan.md")
        try macA.write("private", "image.png")
        try macA.write("![](../image.png)\n", "Trip/Diary.md")
        await settle()
        let plan = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try macA.move("Trip/assets/image.png", to: "Trip/assets/beach.png")
        await settle()
        let diary = try await shareFromMacA("Trip/Diary.md")
        await settle()

        #expect(!contentsInShare(of: plan).contains("private"))
        #expect(contentsInShare(of: diary) == ["private"])
    }

    /// Relaunched while locked, this device can't tell what the shared note links.
    @Test
    func aPictureTakesNoPlainNameWhileASharedNoteIsUnread() async throws {
        try macA.write("![](assets/image.png)\n", "Trip/Plan.md")
        try macA.write("# Diary\n", "Trip/Diary.md")
        try macA.write("# Other\n", "Other.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        macA.sync.sharedMedia[root] = nil

        let suffix = { [self] (path: String) in macA.sync.assetClaim(for: macA.folder().appendingPathComponent(path))?.nameSuffix() }
        #expect(suffix("Trip/Diary.md") != nil)
        #expect(suffix("Trip/Plan.md") == nil)
        #expect(suffix("Other.md") == nil)
    }

    /// `isShared`: the note restored is the shared one, whose picture goes back to the name it links.
    @Test(arguments: [false, true])
    func aRestoredNotesPictureStaysOutOfTheShareOfANoteThatLinksItsName(isShared: Bool) async throws {
        try macA.write("beach", "assets/image.png")
        try macA.write("![](assets/image.png)\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let away = try TemporaryFolder()
        defer { away.cleanUp() }
        let name = isShared ? "Plan.md" : "Diary.md"
        let note = macA.folder().appendingPathComponent(name)
        if !isShared {
            try macA.move("assets/image.png", to: "assets/beach.png")
            try macA.write("![](assets/image.png)\n", name)
        }
        await settle()
        let image = away.url.appendingPathComponent("image.png")
        try Data("private".utf8).write(to: image)
        try? FileManager.default.removeItem(at: macA.folder().appendingPathComponent("assets/image.png"))

        let restored = FileOperations.putBack(
            ["assets/image.png": TrashedItem(url: image, identity: nil)], beside: note,
            reserved: macA.sync.linkedNames(around: note, besides: note), keys: nil
        )
        await settle()
        #expect(restored.companions.map(\.lastPathComponent) == [isShared ? "image.png" : "image-2.png"])
        #expect(contentsInShare(of: root).contains("private") == isShared)
    }

    @Test
    func aRestoredNotesPictureStaysOutOfTheShareOfTheNoteAtItsPlaceNow() async throws {
        let trash = RecentlyDeletedTrash(
            directory: macA.profile.applicationSupportDirectory.appendingPathComponent("Deleted"), ownRoot: macA.folder(), provider: nil
        )
        try macA.write("private", "assets/image.png")
        let old = try macA.write("![](assets/image.png)\n", "Plan.md")
        await settle()
        _ = try trash.trash(old, with: [macA.folder().appendingPathComponent("assets/image.png")])
        await settle()
        try macA.write("beach", "assets/image.png")
        try macA.write("# New\n\n![](assets/image.png)\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macA.move("assets/image.png", to: "assets/beach.png")
        await settle()

        let item = try #require(trash.items().first)
        _ = try trash.restore(item, reserved: macA.sync.linkedNames(restoringTo: item.original))
        await settle()
        #expect(macA.read("Plan 2.md") != nil)
        #expect(!contentsInShare(of: root).contains("private"))
    }

    @Test
    func aTrashedSharedNoteReservesNoName() async throws {
        try macA.write("![](assets/image.png)\n", "Plan.md")
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        let image = macA.folder().appendingPathComponent("assets/image.png")
        #expect(macA.sync.linkedNames(around: image)?.reserves(image) == true)
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        await settle()
        #expect(macA.sync.linkedNames(around: image)?.reserves(image) != true)
    }

    @Test(arguments: [false, true])
    func aPictureTakesNoPlainNameWhileSyncIsAway(isOffline: Bool) async throws {
        try macA.write("beach", "assets/image.png")
        try macA.write("![](assets/image.png)\n", "Plan.md")
        try macA.write("# Diary\n", "Diary.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macA.move("assets/image.png", to: "assets/beach.png")
        await settle()
        if isOffline {
            cloud.accountFailure = URLError(.notConnectedToInternet)
            await macA.restart()
        } else {
            macA.sync.stop()
        }
        let pasted = try AssetImporter.importData(
            Data("private".utf8), named: "image", pathExtension: "png", into: macA.folder(),
            claim: macA.sync.assetClaim(for: macA.folder().appendingPathComponent("Diary.md"))
        )
        #expect(pasted.source != "assets/image.png")
        try macA.write("![](\(pasted.source))\n", "Diary.md")
        cloud.accountFailure = nil
        if !isOffline {
            await macA.sync.start(refetching: true)
        }
        await settle()
        #expect(macB.read(pasted.source) == "private")
        #expect(!contentsInShare(of: root).contains("private"))
    }

    @Test
    func aPictureKeepsItsNameWithNothingSharedAndSyncOff() async throws {
        try macA.write("![](assets/image.png)\n", "Plan.md")
        await settle()
        macA.sync.stop()
        #expect(macA.sync.linkedNames(around: macA.folder().appendingPathComponent("Diary.md")) == nil)
    }
}
