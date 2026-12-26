import Foundation
import Testing

@testable import MarkneatKit

/// Whether sync pairs each link of a shared note with the one it took the place of, whatever else Markneat rewrites, in the
/// note or in others.
extension WorkspaceSyncTests {
    enum OtherRewrite: CaseIterable {
        case none
        case byAMove
        case bySharing
    }

    enum PictureBefore: CaseIterable {
        case fromMyOtherMac
        case anotherPersons
        case anotherPersonsReplaced
    }

    /// Another note's `image.png` becomes `image-2.png`, as the picture added here is named.
    @Test(arguments: OtherRewrite.allCases, PictureBefore.allCases)
    func aPictureJoinsThoughAnotherNotesWasRenamedAsIt(_ other: OtherRewrite, _ before: PictureBefore) async throws {
        try macA.write("# Plan\n", "Work/Plan.md")
        try macA.write("![](assets/image.png)\n", "Home/List.md")
        try macA.write("one", "Home/assets/image.png")
        if other == .byAMove {
            try macA.write("![](assets/image.png)\n", "Inbox/Errands.md")
            try macA.write("two", "Inbox/assets/image.png")
        } else {
            try macA.write("![](assets/image.png)\n", "Home/Errands.md")
        }
        await syncBoth()
        let root = try await shareFromMacA("Work/Plan.md")
        switch other {
        case .none: break
        case .byAMove: try moveInMarkneat("Inbox/Errands.md", to: "Home")
        case .bySharing: _ = try await shareFromMacA("Home/Errands.md")
        }
        await settle()
        #expect(macA.read("Home/Errands.md") == "![](assets/image\(other == .none ? "" : "-2").png)\n")
        if before == .fromMyOtherMac {
            try macB.write("other", "Work/assets/image.png")
            try macB.write("# Plan\n\n![](assets/image.png)\n", "Work/Plan.md")
        } else {
            participantAdds("theirs", at: "Work/assets/image.png", to: root)
            try participantWrites("# Plan\n\n![](assets/image.png)\n", "Work/Plan.md")
        }
        await settle()

        try macA.write("mine", "Work/assets/image-2.png")
        let kept = before == .anotherPersonsReplaced ? "" : "![](assets/image.png)\n\n"
        try macA.write("# Plan\n\n\(kept)![](assets/image-2.png)\n", "Work/Plan.md")
        await settle()

        #expect(pathsInShare(of: root).contains("Work/assets/image-2.png"))
    }

    enum FolderBack: CaseIterable {
        case renamed
        case renamedOnOtherMac
        case undone
    }

    /// The rename rewrites the wiki link too.
    @Test(arguments: FolderBack.allCases)
    func aFileAddedWhereAnotherPersonsLinkLeadsStaysOutThoughAWikiLinkFollowedToo(_ how: FolderBack) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("other", "Receipts/Index.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let text = "[[Receipts/Index]] ![](Receipts/Taxes.pdf)\n"
        try participantWrites(text, "Plan.md")
        await settle()

        let folder = macA.folder()
        let (old, new) = (folder.appendingPathComponent("Receipts"), folder.appendingPathComponent("2026"))
        let outcome = try rename("Receipts", to: "2026", following: "Plan.md", on: how == .renamedOnOtherMac ? macB : macA)
        await settle()
        #expect(macA.read("Plan.md") == "[[2026/Index]] ![](2026/Taxes.pdf)\n")
        if how == .undone {
            try macA.move("2026", to: "Receipts")
            #expect(LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: macA.rewrites, root: folder).isEmpty)
            await settle()
            #expect(macA.read("Plan.md") == text)
        }
        try macA.write("private", (how == .undone ? "Receipts" : "2026") + "/Taxes.pdf")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// Their first link holds what looks like a tag with a link of its own, but only until the folder's new name is written.
    @Test(arguments: [true, false])
    func aFileAnotherPersonNamedStaysOutThoughTheirTextShiftsWhereLinksAre(onOtherMac: Bool) async throws {
        try macA.write("![](photo.png)\n", "Plan.md")
        try macA.write("mine", "photo.png")
        try macA.write("other", "Receipts/Other.txt")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("[x](Receipts/<img) src=q.png> ![](photo.png) ![](Taxes.pdf)\n", "Plan.md")
        await settle()

        try rename("Receipts", to: "2026", following: "Plan.md", on: onOtherMac ? macB : macA)
        await settle()
        #expect(macA.read("Plan.md") == "[x](2026/%3Cimg) src=q.png> ![](photo.png) ![](Taxes.pdf)\n")
        try macA.write("private", "Taxes.pdf")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == ["photo.png"])
    }

    /// `edits`: the note is saved again before sync compares it, as when a rename lands in the open note.
    @Test(arguments: [true, false])
    func aFileThatTakesTheNewNameOfAnotherPersonsPictureStaysOut(edits: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("theirs", at: "image.png", to: root)
        try participantWrites("![](image.png) ![[image.png]]\n", "Plan.md")
        await settle()

        try rename("image.png", to: "map.png", following: "Plan.md", on: macA)
        #expect(macA.read("Plan.md") == "![](map.png) ![[map.png]]\n")
        if edits {
            try macA.write("More\n\n![](map.png) ![[map.png]]\n", "Plan.md")
        }
        await settle()
        #expect(pathsInShare(of: root) == ["map.png"])
        _ = try await trash("map.png", on: macA)
        await settle()
        try macA.write("private", "map.png")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    enum TextFileLink: CaseIterable {
        case anotherPersons
        /// Only linked by this person before another shows it.
        case shownByAnotherPerson
        case mine
    }

    /// A text file a rename makes a PDF.
    @Test(arguments: TextFileLink.allCases, [true, false])
    func aLinkStaysWhoseverItWasOnceItsFileBecomesMedia(_ link: TextFileLink, onOtherMac: Bool) async throws {
        try macA.write(link == .shownByAnotherPerson ? "[scan](Scan.txt)\n" : "# Plan\n", "Plan.md")
        try macA.write("scan", "Scan.txt")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        if link == .mine {
            try macA.write("![scan](Scan.txt)\n", "Plan.md")
        } else {
            try participantWrites("![scan](Scan.txt)\n", "Plan.md")
        }
        await settle()
        #expect(pathsInShare(of: root).isEmpty)

        try rename("Scan.txt", to: "Scan.pdf", following: "Plan.md", on: onOtherMac ? macB : macA)
        await settle()

        #expect(macA.read("Plan.md") == "![scan](Scan.pdf)\n")
        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == (link == .mine ? ["Scan.pdf"] : []))
    }

    /// Theirs takes the name this person's had first.
    @Test
    func aReplacementOfMyRenamedPictureJoinsThoughAnotherPersonsTookItsFirstName() async throws {
        try macA.write("![](a.png)\n", "Plan.md")
        try macA.write("mine", "a.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try rename("a.png", to: "b.png", following: "Plan.md", on: macA)
        await settle()
        participantAdds("theirs", at: "a.png", to: root)
        try participantWrites("![](b.png) ![](a.png)\n", "Plan.md")
        await settle()
        try rename("b.png", to: "c.png", following: "Plan.md", on: macA)
        await settle()
        #expect(pathsInShare(of: root) == ["a.png", "c.png"])

        _ = try await trash("c.png", on: macA)
        await settle()
        try macA.write("newer", "c.png")
        await settle()

        #expect(pathsInShare(of: root) == ["a.png", "c.png"])
    }

    /// One name is one person's link's before, and the other's after, in one version. Both files are then replaced.
    @Test(arguments: [["a", "b", "c"], ["one", "two", "three"], ["x", "y", "z"]], [true, false])
    func eachLinkStaysWhoseverItWasThoughMyOtherMacGaveOneTheOthersName(names: [String], theirsTakesMine: Bool) async throws {
        let (theirs, mine, free) = (names[0] + ".png", names[1] + ".png", names[2] + ".png")
        try macA.write("![](\(mine))\n", "Plan.md")
        try macA.write("mine", mine)
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("theirs", at: theirs, to: root)
        try participantWrites("![](\(mine)) ![](\(theirs))\n", "Plan.md")
        await settle()

        let (first, second) = theirsTakesMine ? (mine, theirs) : (theirs, mine)
        try rename(first, to: free, following: "Plan.md", on: macB)
        try rename(second, to: first, following: "Plan.md", on: macB)
        await settle()
        let (myNew, theirNew) = theirsTakesMine ? (free, mine) : (theirs, free)
        #expect(macA.read("Plan.md") == "![](\(myNew)) ![](\(theirNew))\n")
        macB.sync.stop()
        for file in [myNew, theirNew] {
            _ = try await trash(file, on: macA)
        }
        await macA.sync()
        try macA.write("newer", myNew)
        try macA.write("private", theirNew)
        await macA.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        _ = try await shareFromMacA("Plan.md")
        await macA.sync()

        #expect(pathsInShare(of: root) == [myNew])
    }

    /// This person's own only links to the file, by another spelling, and it's added once its folder has its new name.
    @Test
    func aFileAnotherPersonShowsStaysOutOnceBothLinksToItAreRenamedAlike() async throws {
        try macA.write("[Taxes](./Receipts/Taxes.pdf)\n", "Plan.md")
        try macA.write("other", "Receipts/Other.txt")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("[Taxes](./Receipts/Taxes.pdf) ![](Receipts/Taxes.pdf)\n", "Plan.md")
        await settle()

        try rename("Receipts", to: "2026", following: "Plan.md", on: macA)
        await settle()
        #expect(macA.read("Plan.md") == "[Taxes](2026/Taxes.pdf) ![](2026/Taxes.pdf)\n")
        try macA.write("private", "2026/Taxes.pdf")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// In one version, with more text.
    @Test
    func aPictureMyOtherMacPutInPlaceOfAnotherPersonsLinkToANoteJoinsTheNextShare() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("Index\n", "Index.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("[See](Index.md)\n", "Plan.md")
        await settle()
        try macB.write("mine", "photo.png")
        try macB.write("Mine: ![](photo.png)\n", "Plan.md")
        await settle()
        macB.sync.stop()

        _ = try await trash("photo.png", on: macA)
        await macA.sync()
        try macA.write("newer", "photo.png")
        await macA.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        _ = try await shareFromMacA("Plan.md")
        await macA.sync()

        #expect(pathsInShare(of: root) == ["photo.png"])
    }
}
