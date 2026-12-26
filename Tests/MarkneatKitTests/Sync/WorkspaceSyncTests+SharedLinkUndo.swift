import Foundation
import Testing

@testable import MarkneatKit

/// Whether what a rename did to a shared note's links is gone once it's undone, or once the note is, so no link added later
/// stands as one of those.
extension WorkspaceSyncTests {
    /// Undoes `rename(_:to:following:on:)`'s `outcome`, on Mac A.
    private func undoRename(_ path: String, to new: String, _ outcome: LinkFollower.Outcome) throws {
        let folder = macA.folder()
        let (old, new) = (folder.appendingPathComponent(path), folder.appendingPathComponent(new))
        try FileManager.default.moveItem(at: new, to: old)
        macA.sync.itemMoved(from: new, to: old)
        #expect(LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: macA.rewrites, root: folder).isEmpty)
    }

    /// Both before sync compares the note, whose text is then as it last read it.
    @Test(arguments: [true, false])
    func aPictureJoinsUnderANameAnUndoneOrRedoneRenameFreed(isRedone: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("theirs", at: "image.png", to: root)
        try participantWrites("![](image.png)\n", "Plan.md")
        await settle()
        let outcome = try rename("image.png", to: "map.png", following: "Plan.md", on: macA)
        if isRedone {
            await settle()
        }
        try undoRename("image.png", to: "map.png", outcome)
        if isRedone {
            try rename("image.png", to: "map.png", following: "Plan.md", on: macA)
        }
        await settle()
        let (theirs, free) = isRedone ? ("map.png", "image.png") : ("image.png", "map.png")
        #expect(macA.read("Plan.md") == "![](\(theirs))\n")

        try macA.write("mine", free)
        try macA.write("![](\(theirs)) ![](\(free))\n", "Plan.md")
        await settle()

        #expect(pathsInShare(of: root) == [theirs, free])
    }

    /// They link the name this person's own file had before its rename, undone and redone before sync compares the note.
    @Test
    func aFileUnderANameARedoneRenameFreedStaysOutOnceAnotherPersonLinksIt() async throws {
        try macA.write("![](Scan.pdf)\n", "Plan.md")
        try macA.write("mine", "Scan.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let outcome = try rename("Scan.pdf", to: "Map.pdf", following: "Plan.md", on: macA)
        await settle()
        try undoRename("Scan.pdf", to: "Map.pdf", outcome)
        try rename("Scan.pdf", to: "Map.pdf", following: "Plan.md", on: macA)
        await settle()

        try participantWrites("![](Map.pdf) ![](Scan.pdf)\n", "Plan.md")
        await settle()
        try macA.write("private", "Scan.pdf")
        await settle()

        #expect(pathsInShare(of: root) == ["Map.pdf"])
    }

    /// Both renamed before sync compares, so the shared picture's record could be taken for the other file's.
    @Test
    func aFileAnotherPersonNamedStaysOutThoughItTakesTheNameOfASharedPicture() async throws {
        try macA.write("![](b.png)\n", "Plan.md")
        try macA.write("mine", "b.png")
        try macA.write("private", "a.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](b.png)\n![](a.png)\n", "Plan.md")
        await settle()

        try rename("b.png", to: "c.png", following: "Plan.md", on: macA)
        try rename("a.png", to: "b.png", following: "Plan.md", on: macA)
        await settle()

        #expect(macA.read("Plan.md") == "![](c.png)\n![](b.png)\n")
        #expect(pathsInShare(of: root) == ["c.png"])
    }

    /// The other note's picture got the same new name there, before that note and its pictures went.
    @Test
    func aFileAnotherPersonNamedStaysOutOnceTheNoteTakesThePlaceOfOneRewritten() async throws {
        for (path, text) in [
            ("Inbox/Plan.md", "![](assets/image.png)\n"), ("Inbox/assets/image.png", "one"),
            ("Home/List.md", "![](assets/image.png)\n"), ("Home/assets/image.png", "two"),
            ("Work/Plan.md", "![](assets/image.png)\n"), ("Work/assets/image.png", "mine")
        ] {
            try macA.write(text, path)
        }
        await syncBoth()
        let root = try await shareFromMacA("Work/Plan.md")
        await settle()
        try moveInMarkneat("Inbox/Plan.md", to: "Home")
        await settle()
        #expect(macA.read("Home/Plan.md") == "![](assets/image-2.png)\n")
        for path in ["Home/Plan.md", "Home/assets/image-2.png", "Home/List.md", "Home/assets/image.png"] {
            _ = try await trash(path, on: macA)
        }
        try participantWrites("![](assets/image.png) ![](assets/image-2.png)\n", "Work/Plan.md")
        await settle()

        try moveInMarkneat("Work/Plan.md", to: "Home")
        await settle()
        try macA.write("private", "Home/assets/image-2.png")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == ["Home/assets/image.png"])
    }

    /// The other note held the same text, so what its rename did would wait for this one's.
    @Test
    func aPictureJoinsOnceTheNoteTakesThePlaceOfOneRewritten() async throws {
        for (path, text) in [
            ("Inbox/Plan.md", "![](assets/image.png)\n"), ("Inbox/assets/image.png", "one"),
            ("Home/List.md", "![](assets/image.png)\n"), ("Home/assets/image.png", "two"), ("Work/Plan.md", "# Plan\n")
        ] {
            try macA.write(text, path)
        }
        await syncBoth()
        let root = try await shareFromMacA("Work/Plan.md")
        participantAdds("theirs", at: "Work/assets/image.png", to: root)
        try participantWrites("![](assets/image.png)\n", "Work/Plan.md")
        await settle()
        try moveInMarkneat("Inbox/Plan.md", to: "Home")
        await settle()
        for path in ["Home/Plan.md", "Home/assets/image-2.png", "Home/List.md", "Home/assets/image.png"] {
            _ = try await trash(path, on: macA)
        }
        await settle()
        try moveInMarkneat("Work/Plan.md", to: "Home")
        await settle()

        try macA.write("mine", "Home/assets/image-2.png")
        try macA.write("![](assets/image.png) ![](assets/image-2.png)\n", "Home/Plan.md")
        await settle()

        #expect(pathsInShare(of: root) == ["Home/assets/image.png", "Home/assets/image-2.png"])
    }

    /// Its folder was listed before the rename, so that compare knows nothing of it.
    @Test
    func aFileAnotherPersonNamedStaysOutThoughItsFolderIsRenamedAsSyncCompares() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("other", "Receipts/Other.txt")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Receipts/Taxes.pdf)\n", "Plan.md")
        await settle()

        let count = macA.rewrites.linkRenameCount
        try rename("Receipts", to: "2026", following: "Plan.md", on: macA)
        await macA.sync.queueShareMembership(in: .workspace(.notes), root: macA.folder(), listedAfter: count)
        await settle()
        try macA.write("private", "2026/Taxes.pdf")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }
}
