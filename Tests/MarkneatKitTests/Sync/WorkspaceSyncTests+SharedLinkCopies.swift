import Foundation
import Testing

@testable import MarkneatKit

/// This person's own copies, under their own links, of a file that stays out as another person named it.
extension WorkspaceSyncTests {
    enum Original: CaseIterable {
        case stays
        case trashed
        /// Under another record.
        case putBack
    }

    private func shareWithAFileLeftOut() async throws -> SyncRecordID {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](map.png)\n", "Plan.md")
        await settle()
        #expect(pathsInShare(of: root).isEmpty)
        return root
    }

    private func handle(_ original: Original) async throws {
        if original != .stays {
            let trashed = try await trash("map.png", on: macA)
            await settle()
            if original == .putBack {
                try putBack(trashed, "map.png", on: macA)
            }
        }
        await settle()
    }

    @Test(arguments: Original.allCases)
    func aCopyOfAFileLeftOutJoins(_ original: Original) async throws {
        let root = try await shareWithAFileLeftOut()
        try await handle(original)

        try macA.write("map", "assets/photo.png")
        try macA.write("![](assets/photo.png)\n", "Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["assets/photo.png"])

        try macA.write("map", "assets/photo-2.png")
        try macA.write("![](assets/photo.png) ![](assets/photo-2.png)\n", "Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["assets/photo.png", "assets/photo-2.png"])
    }

    @Test
    func aCopyOfAFileLeftOutJoinsThoughItsLinkCameFirst() async throws {
        let root = try await shareWithAFileLeftOut()

        try macA.write("![](assets/photo.png)\n", "Plan.md")
        await settle()
        try macA.write("map", "assets/photo.png")
        await settle()

        #expect(pathsInShare(of: root) == ["assets/photo.png"])
    }

    /// The copy synced before the other Mac linked it, so its link comes here ahead of its place in the share. Another note
    /// shows it too, so sharing again makes a copy.
    @Test
    func aCopyOfAFileLeftOutThatMyOtherMacLinksJoinsTheNextShare() async throws {
        let root = try await shareWithAFileLeftOut()
        try macB.write("map", "assets/photo.png")
        try macB.write("![](assets/photo.png)\n", "Diary.md")
        await settle()
        try macB.write("![](assets/photo.png)\n", "Plan.md")
        await macB.sync()
        await macB.sync()
        #expect(pathsInShare(of: root) == ["assets/photo.png"])
        cloud.restamp(try #require(cloud.fileID("assets/photo.png"))) { $0.parent = nil }
        await macA.sync()
        await macA.sync()
        await settle()

        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(macA.read("Plan.md") == "![](assets/photo-2.png)\n")
        #expect(pathsInShare(of: root).contains("assets/photo-2.png"))
    }

    /// Another note shows it too, so sharing makes a copy for the share alone.
    @Test(arguments: Original.allCases, [true, false])
    func aCopyOfAFileLeftOutJoinsTheNextShare(_ original: Original, fromOtherMac: Bool) async throws {
        let root = try await shareWithAFileLeftOut()
        try macA.write("map", "assets/photo.png")
        try macA.write("![](assets/photo.png)\n", "Plan.md")
        try macA.write("![](assets/photo.png)\n", "Diary.md")
        await settle()
        try await handle(original)

        for mac in fromOtherMac ? [macB, macA] : [macA, macB] {
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await settle()
            _ = try await share("Plan.md", from: mac)
            await settle()
            #expect(macA.read("Plan.md") == "![](assets/photo-2.png)\n")
            #expect(pathsInShare(of: root).contains("assets/photo-2.png"))
        }
    }

    /// The note went and came back, so its first share left the file out by what it held.
    @Test(arguments: Original.allCases)
    func aCopyOfAFileLeftOutJoinsOnceTheNotePutBackIsShared(_ original: Original) async throws {
        _ = try await shareWithAFileLeftOut()
        let note = try await trash("Plan.md", on: macA)
        await settle()
        try await handle(original)
        try putBack(note, "Plan.md", on: macA)
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        #expect(pathsInShare(of: root).isEmpty)

        try macA.write("map", "assets/photo.png")
        try macA.write("![](assets/photo.png)\n", "Plan.md")
        await settle()

        #expect(pathsInShare(of: root) == ["assets/photo.png"])
    }

    /// It also gets words, so nothing says the link only changed where it leads.
    @Test
    func aPictureMyOtherMacPutInPlaceOfAnotherPersonsPickJoinsTheNextShare() async throws {
        let root = try await shareWithAFileLeftOut()
        try macB.write("mine", "assets/photo.png")
        try macB.write("Mine:\n\n![](assets/photo.png)\n", "Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["assets/photo.png"])
        try macA.write("![](assets/photo.png)\n", "Diary.md")
        await settle()

        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()

        #expect(macA.read("Plan.md") == "Mine:\n\n![](assets/photo-2.png)\n")
        #expect(pathsInShare(of: root).contains("assets/photo-2.png"))
    }

    /// What's written in the copy later would go to them.
    @Test
    func aCopyAMoveMakesOfAFileLeftOutStaysOutThoughTheShareHoldsTheSame() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("blank", "Trips/W9.pdf")
        try macA.write("![](W9.pdf)\n", "Trips/Diary.md")
        try macA.write("Other\n", "Work/Other.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        participantAdds("blank", at: "Trips/form.pdf", to: root)
        try participantWrites("![](W9.pdf) ![](form.pdf)\n", "Trips/Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["Trips/form.pdf"])

        try moveInMarkneat("Trips/Plan.md", to: "Work")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.fileID("Work/W9.pdf") != nil)
        #expect(parent(of: "Work/W9.pdf") == nil)
    }

    enum CopyMade: CaseIterable {
        case byAMove
        /// Its name is taken where the note goes.
        case byAMoveUnderAnotherName
        case bySharing
    }

    /// Another note shows the one they added too, so it stays where it is.
    @Test(arguments: CopyMade.allCases)
    func aFileThatTakesTheNameOfACopyOfAnotherPersonsPictureStaysOut(_ how: CopyMade) async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("another", how == .byAMoveUnderAnotherName ? "Work/assets/image.png" : "Work/other.png")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        participantAdds("theirs", at: "Trips/assets/image.png", to: root)
        try participantWrites("![](assets/image.png)\n", "Trips/Plan.md")
        await settle()
        try macA.write("![](assets/image.png)\n", "Trips/Diary.md")
        await settle()
        if how == .bySharing {
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await settle()
            _ = try await shareFromMacA("Trips/Plan.md")
        } else {
            try moveInMarkneat("Trips/Plan.md", to: "Work")
        }
        await settle()
        let copy = switch how {
        case .byAMove: "Work/assets/image.png"
        case .byAMoveUnderAnotherName: "Work/assets/image-2.png"
        case .bySharing: "Trips/assets/image-2.png"
        }
        #expect(parent(of: copy) == root.name)

        _ = try await trash(copy, on: macA)
        await settle()
        try macA.write("private", copy)
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.fileID(copy) != nil)
        #expect(parent(of: copy) == nil)
    }
}
