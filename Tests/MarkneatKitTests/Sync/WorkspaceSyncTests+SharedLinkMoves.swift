import Foundation
import Testing

@testable import MarkneatKit

/// Whose links bring files into a share once the note or its files change (`SharedLinks`).
extension WorkspaceSyncTests {
    func moveInMarkneat(_ path: String, to folder: String, on mac: SyncTestMac? = nil) throws {
        let mac = mac ?? macA
        let root = mac.folder()
        _ = try AssetAwareMover.transfer(.init(
            item: root.appendingPathComponent(path), folder: root.appendingPathComponent(folder), mode: .move,
            crossesWorkspaces: false, rewrites: mac.rewrites, root: root
        ))
    }

    func pathsInShare(of root: SyncRecordID) -> Set<String> {
        Set(cloud.records.values.filter { $0.parent == root.name }.compactMap {
            SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload)?.path
        })
    }

    @Test(arguments: [true, false])
    func aFileAnotherPersonNamedStaysOutOnceTheNoteMovesToIt(inMarkneat: Bool) async throws {
        try macA.write("# Plan\n", "Trips/2026/Plan.md")
        try macA.write("private", "Work/Taxes.pdf")
        await syncBoth()
        _ = try await shareFromMacA("Trips/2026/Plan.md")
        try participantWrites("# Plan\n\n![](../Work/Taxes.pdf)\n", "Trips/2026/Plan.md")
        await settle()

        if inMarkneat {
            try moveInMarkneat("Trips/2026/Plan.md", to: "Work")
        } else {
            try macA.move("Trips/2026/Plan.md", to: "Work/Plan.md")
        }
        await settle()

        #expect(cloud.fileID("Work/Plan.md") != nil)
        #expect(parent(of: "Work/Taxes.pdf") == nil)
    }

    @Test
    func aLinkArrivingAsTheNoteMovesHereBringsNoFileIn() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Work/Taxes.pdf")
        await syncBoth()
        _ = try await shareFromMacA("Trips/Plan.md")

        try macA.move("Trips/Plan.md", to: "Work/Plan.md")
        try participantWrites("# Plan\n\n![](../Work/Taxes.pdf)\n", "Trips/Plan.md")
        await settle()

        #expect(macA.read("Work/Plan.md") == "# Plan\n\n![](../Work/Taxes.pdf)\n")
        #expect(parent(of: "Work/Taxes.pdf") == nil)
    }

    /// The move copies an image that another note shows too, under another name where its own is taken.
    @Test(arguments: [true, false])
    func aCopyAMoveMakesOfAnotherPersonsPickStaysOut(clashes: Bool) async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Trips/assets/image.png")
        try macA.write("![](assets/image.png)\n", "Trips/Diary.md")
        try macA.write(clashes ? "another" : "", clashes ? "Work/assets/image.png" : "Work/Other.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        try participantWrites("# Plan\n\n![](assets/image.png)\n", "Trips/Plan.md")
        await settle()

        try moveInMarkneat("Trips/Plan.md", to: "Work")
        await settle()

        #expect(cloud.fileID(clashes ? "Work/assets/image-2.png" : "Work/assets/image.png") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    enum LinkMadeOwn: CaseIterable {
        case renamed
        case removedAndPutBack
        /// With its note, then shared anew. The move comes `Before` or `After`.
        case noteTrashedBefore
        case noteTrashedAfter
    }

    /// The link counts as this person's, and the copy keeps its name.
    @Test(arguments: LinkMadeOwn.allCases)
    func aCopyAMoveMakesOfAnotherPersonsPickStaysOutThoughItsLinkWasMadeAnew(_ how: LinkMadeOwn) async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Trips/assets/image.png")
        try macA.write("![](assets/image.png)\n", "Trips/Diary.md")
        try macA.write("Other\n", "Work/Other.md")
        await syncBoth()
        var root = try await shareFromMacA("Trips/Plan.md")
        try participantWrites("![](assets/image.png)\n", "Trips/Plan.md")
        await settle()
        var copy = "Work/assets/image.png"

        switch how {
        case .renamed:
            try macA.move("Trips/assets/image.png", to: "Trips/assets/scan.png")
            try macA.write("![](assets/scan.png)\n", "Trips/Plan.md")
            try macA.write("![](assets/scan.png)\n", "Trips/Diary.md")
            copy = "Work/assets/scan.png"
        case .removedAndPutBack:
            try macA.write("# Plan\n", "Trips/Plan.md")
            await settle()
            try macA.write("![](assets/image.png)\n", "Trips/Plan.md")
        case .noteTrashedBefore, .noteTrashedAfter:
            try putBack(await trash("Trips/Plan.md", on: macA), "Trips/Plan.md", on: macA)
            await settle()
            if how == .noteTrashedAfter {
                root = try await shareFromMacA("Trips/Plan.md")
            }
        }
        await settle()
        try moveInMarkneat("Trips/Plan.md", to: "Work")
        await settle()
        if how == .noteTrashedBefore {
            root = try await shareFromMacA("Work/Plan.md")
            await settle()
        }
        #expect(cloud.fileID(copy) != nil)
        #expect(pathsInShare(of: root).isEmpty)

        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await share("Work/Plan.md", from: macB)
        await settle()
        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// What it replaced held the same, and still stays out.
    @Test
    func aCopyAMoveMakesOfThePersonsReplacementJoins() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("map", "Trips/map.png")
        try macA.write("Other\n", "Work/Other.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        try participantWrites("![](map.png)\n", "Trips/Plan.md")
        await settle()
        try macA.write("map", "Trips/assets/map.png")
        try macA.write("![](assets/map.png)\n", "Trips/Plan.md")
        try macA.write("![](assets/map.png)\n", "Trips/Diary.md")
        await settle()
        #expect(pathsInShare(of: root) == ["Trips/assets/map.png"])

        try moveInMarkneat("Trips/Plan.md", to: "Work")
        await settle()

        #expect(pathsInShare(of: root) == ["Trips/assets/map.png", "Work/assets/map.png"])
    }

    /// The move was on the other Mac, whose copy is still being sent as the moved note is read here.
    @Test
    func aCopyThatComesAfterItsMovedNoteStaysOut() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Trips/assets/image.png")
        try macA.write("![](assets/image.png)\n", "Trips/Diary.md")
        try macA.write("Other\n", "Work/Other.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        try participantWrites("![](assets/image.png)\n", "Trips/Plan.md")
        await settle()
        try macA.write("# Plan\n", "Trips/Plan.md")
        await macA.sync()
        try macA.write("![](assets/image.png)\n", "Trips/Plan.md")
        await settle()

        try macB.move("Trips/Plan.md", to: "Work/Plan.md")
        await settle()
        try macB.write("private", "Work/assets/image.png")
        await settle()

        #expect(cloud.fileID("Work/Plan.md") == root)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// They'd get what's written in it later. The one they added is still there, under another name.
    @Test
    func aCopyUnderTheOldNameOfWhatAnotherPersonAddedStaysOut() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("blank", at: "Form.pdf", to: root)
        try participantWrites("![](Form.pdf)\n", "Plan.md")
        await settle()

        try macA.move("Form.pdf", to: "Form blank.pdf")
        await settle()
        try macA.write("blank", "Form.pdf")
        await settle()

        #expect(cloud.fileID("Form.pdf") != nil)
        #expect(pathsInShare(of: root) == ["Form blank.pdf"])
    }

    /// Whoever added its link, the others see the original already, and would lose it from the note without the copy.
    @Test(arguments: [true, false], [true, false])
    func aCopyAMoveMakesOfAnImageInTheShareJoins(clashes: Bool, isUpgraded: Bool) async throws {
        try macA.write("# Plan\n\n![](assets/image.png)\n", "Trips/Plan.md")
        try macA.write("map", "Trips/assets/image.png")
        try macA.write(clashes ? "another" : "", clashes ? "Work/assets/image.png" : "Work/Other.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        #expect(pathsInShare(of: root) == ["Trips/assets/image.png"])
        try macA.write("![](assets/image.png)\n", "Trips/Diary.md")
        if isUpgraded {
            // Shared before Markneat noted links, all of which then read as arrived.
            macA.sync.store?.setLinks(of: root, SyncBaseStore.KeptLinks())
            await settle()
        }

        try moveInMarkneat("Trips/Plan.md", to: "Work")
        await settle()

        #expect(pathsInShare(of: root) == ["Trips/assets/image.png", clashes ? "Work/assets/image-2.png" : "Work/assets/image.png"])
    }

    /// The copy joins, but the link that led to it stays the other person's, wherever it leads next.
    @Test
    func aLinkWhoseImageAMoveCopiedBringsNoOtherFileIn() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Home/assets/image.png")
        try macA.write("Other\n", "Work/Other.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        participantAdds("theirs", at: "Trips/assets/image.png", to: root)
        try participantWrites("![](assets/image.png)\n", "Trips/Plan.md")
        await settle()
        try macA.write("![](assets/image.png)\n", "Trips/Diary.md")
        await settle()

        try moveInMarkneat("Trips/Plan.md", to: "Work")
        await settle()
        #expect(pathsInShare(of: root) == ["Trips/assets/image.png", "Work/assets/image.png"])
        try macA.move("Work/Plan.md", to: "Home/Plan.md")
        await settle()

        #expect(cloud.fileID("Home/Plan.md") == root)
        #expect(parent(of: "Home/assets/image.png") == nil)
    }

    /// They'd get what's written in it later.
    @Test
    func aFileThatStartsAsACopyOfAnotherPersonsStaysOut() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("blank form", at: "Blank.pdf", to: root)
        try participantWrites("![](Form.pdf)\n", "Plan.md")
        await settle()

        try macA.write("blank form", "Form.pdf")
        await settle()

        #expect(cloud.fileID("Form.pdf") != nil)
        #expect(parent(of: "Form.pdf") == nil)
    }

    /// Moved without its images, as in Finder, the note's links lead to other files.
    @Test
    func aLinkToAnImageAnotherPersonAddedBringsNoOtherFileIn() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Work/pic.png")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        participantAdds("theirs", at: "Trips/pic.png", to: root)
        try participantWrites("![](pic.png)\n", "Trips/Plan.md")
        await settle()
        #expect(macA.read("Trips/pic.png") == "theirs")

        try macA.move("Trips/Plan.md", to: "Work/Plan.md")
        await macA.sync()
        await macA.sync()

        #expect(cloud.fileID("Work/Plan.md") == root)
        #expect(pathsInShare(of: root) == ["Trips/pic.png"])
    }

    @Test(arguments: [true, false])
    func aFileAnotherPersonNamedStaysOutWhenItsRenamedAtOnce(shareEnds: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        if shareEnds {
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        }
        await macA.sync.syncNow()

        try macA.move("Taxes.pdf", to: "Taxes 2026.pdf")
        try macA.write("![](Taxes%202026.pdf)\n", "Plan.md")
        await settle()
        if shareEnds {
            try await shareFromMacA("Plan.md")
            await settle()
        }

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.fileID("Taxes 2026.pdf") != nil)
        #expect(parent(of: "Taxes 2026.pdf") == nil)
    }

    /// The way to share a file that another person named.
    @Test
    func aCopyThatReplacesAnotherPersonsPickJoins() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("# Plan\n\n![](map.png)\n", "Plan.md")
        await settle()
        #expect(parent(of: "map.png") == nil)

        try macA.write("map", "assets/map.png")
        try macA.write("# Plan\n\n![](assets/map.png)\n", "Plan.md")
        await settle()

        #expect(parent(of: "assets/map.png") == root.name)
    }

    /// Neither the picture nor its link is anyone else's, whichever of this account's Macs added each.
    @Test(arguments: [true, false])
    func aPictureMovedIntoTheNotesFolderJoins(onOtherMac: Bool) async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        await settle()
        try macA.write("![](../map.png)\n", "Trips/Plan.md")
        await settle()
        #expect(parent(of: "map.png") == nil)

        let mac = onOtherMac ? macB : macA
        try mac.move("map.png", to: "Trips/map.png")
        try mac.write("![](map.png)\n", "Trips/Plan.md")
        await settle()

        #expect(parent(of: "Trips/map.png") == root.name)
    }

    /// `isAddedAnew`: the plain link goes first.
    @Test(arguments: [true, false])
    func aPlainLinkOfThisAccountsOtherMacBringsItsFileInOnceItsShownHere(isAddedAnew: Bool) async throws {
        try macA.write("[Plan](plan.pdf)\n", "Plan.md")
        try macA.write("plan", "plan.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()

        if isAddedAnew {
            try macB.write("# Plan\n", "Plan.md")
            await settle()
        }
        try macB.write("![](plan.pdf)\n", "Plan.md")
        await settle()

        #expect(parent(of: "plan.pdf") == root.name)
    }

    /// Mac A sees only the version Mac B merged with another person's, which its own account saved.
    @Test
    func aLinkThatComesMergedByThisAccountsOtherMacStaysOutOnceItsFileIsRenamed() async throws {
        try macA.write("One\n\nTwo\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        try participantWrites("One\n\nTwo\n\n![](Taxes.pdf)\n", "Plan.md")
        await macB.sync()
        try macB.write("One, edited\n\nTwo\n\n![](Taxes.pdf)\n", "Plan.md")
        await macB.sync()
        await macA.sync()
        await macA.sync()

        try macA.move("Taxes.pdf", to: "Taxes 2026.pdf")
        try macA.write("One, edited\n\nTwo\n\n![](Taxes%202026.pdf)\n", "Plan.md")
        await settle()

        #expect(cloud.fileID("Taxes 2026.pdf") != nil)
        #expect(parent(of: "Taxes 2026.pdf") == nil)
    }

    @Test(arguments: [
        ("```\n![](Taxes.pdf)\n```\n", "![](Taxes.pdf)\n"),
        ("[Taxes](Taxes.pdf)\n", "![](Taxes.pdf)\n"),
        ("```\n\\[a](<img src=\"Taxes.pdf\">)\n```\n", "\\[a](<img src=\"Taxes.pdf\">)\n"),
        ("~~~\n[foo\nbar]: Taxes.pdf\n\n![foo bar]\n~~~\n", "[foo\nbar]: Taxes.pdf\n\n![foo bar]\n")
    ])
    func aLinkAnotherPersonHidBringsNoFileInOnceItShows(_ hidden: String, _ shown: String) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        _ = try await shareFromMacA("Plan.md")
        try participantWrites(hidden, "Plan.md")
        await settle()

        try macA.write(shown, "Plan.md")
        await settle()

        #expect(parent(of: "Taxes.pdf") == nil)
    }

    /// `showsHere`: who turns this person's plain link into one that shows its file, after another person's edit.
    @Test(arguments: [true, false])
    func aPlainLinkBringsItsFileInOnlyOnceItsShownHere(showsHere: Bool) async throws {
        try macA.write("[Taxes](Taxes.pdf)\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("[Taxes](Taxes.pdf)\n\nThanks\n", "Plan.md")
        await settle()
        #expect(parent(of: "Taxes.pdf") == nil)

        if showsHere {
            try macA.write("![Taxes](Taxes.pdf)\n\nThanks\n", "Plan.md")
        } else {
            try participantWrites("![Taxes](Taxes.pdf)\n\nThanks\n", "Plan.md")
        }
        await settle()

        #expect(parent(of: "Taxes.pdf") == (showsHere ? root.name : nil))
    }

    @Test
    func anImageUnderAFreedNameJoins() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await macB.sync()
        try macB.write("one", "assets/image.png")
        try macB.write("![](assets/image.png)\n", "Plan.md")
        await settle()
        #expect(parent(of: "assets/image.png") == root.name)

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("assets/image.png"))
        try macA.write("# Plan\n", "Plan.md")
        await settle()
        #expect(cloud.fileID("assets/image.png") == nil)
        try macA.write("two", "assets/image.png")
        try macA.write("![](assets/image.png)\n", "Plan.md")
        await settle()

        #expect(parent(of: "assets/image.png") == root.name)
    }
}
