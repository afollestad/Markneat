import Foundation
import Testing

@testable import MarkneatKit

/// Links Markneat writes as this person renames what they lead to, which stay whosever they were.
extension WorkspaceSyncTests {
    /// Renames `path` to `new`, both in the workspace, as Markneat does: sync hears of it, then `note`'s links follow.
    @discardableResult
    func rename(_ path: String, to new: String, following note: String, on mac: SyncTestMac) throws -> LinkFollower.Outcome {
        let folder = mac.folder()
        let (old, new) = (folder.appendingPathComponent(path), folder.appendingPathComponent(new))
        try FileManager.default.moveItem(at: old, to: new)
        mac.sync.itemMoved(from: old, to: new)
        return LinkFollower.follow(
            from: old, to: new, in: [folder.appendingPathComponent(note)], carried: false, rewrites: mac.rewrites, root: folder
        )
    }

    enum NameTaken: CaseIterable {
        case onceTrashed
        case onceRenamed
        /// In the folder the note moves to.
        case elsewhere
    }

    /// `isTheirs`: they added the file too, which stays in the share while the note shows it.
    @Test(arguments: NameTaken.allCases, [true, false])
    func aFileThatTakesTheNameOfOneAnotherPersonLinkedStaysOut(_ how: NameTaken, isTheirs: Bool) async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("another", "Work/map.png")
        if !isTheirs {
            try macA.write("private", "Trips/image.png")
        }
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        if isTheirs {
            participantAdds("theirs", at: "Trips/image.png", to: root)
        }
        try participantWrites("![](image.png)\n", "Trips/Plan.md")
        await settle()
        try rename("Trips/image.png", to: "Trips/map.png", following: "Trips/Plan.md", on: macA)
        await settle()
        #expect(macA.read("Trips/Plan.md") == "![](map.png)\n")
        #expect(pathsInShare(of: root) == (isTheirs ? ["Trips/map.png"] : []))

        switch how {
        case .onceTrashed: _ = try await trash("Trips/map.png", on: macA)
        case .onceRenamed: try macA.move("Trips/map.png", to: "Trips/old.png")
        case .elsewhere: try macA.move("Trips/Plan.md", to: "Work/Plan.md")
        }
        await settle()
        if how != .elsewhere {
            try macA.write("newer", "Trips/map.png")
        }
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(parent(of: how == .elsewhere ? "Work/map.png" : "Trips/map.png") == nil)
    }

    enum FolderRenamed: CaseIterable {
        case here
        case onOtherMac
        /// With an edit of the note's text, both in one version.
        case onOtherMacWithAnEdit
        case onOtherMacOnceTheShareEnded
    }

    /// `wasThere`: the file was, when they linked it.
    @Test(arguments: FolderRenamed.allCases, [true, false])
    func aFileAddedWhereAnotherPersonsLinkLeadsStaysOutOnceItsFolderIsRenamed(_ how: FolderRenamed, wasThere: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("other", "Receipts/Other.txt")
        if wasThere {
            try macA.write("private", "Receipts/Taxes.pdf")
        }
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Receipts/Taxes.pdf)\n", "Plan.md")
        await settle()
        if wasThere {
            _ = try await trash("Receipts/Taxes.pdf", on: macA)
            await settle()
        }
        if how == .onOtherMacOnceTheShareEnded {
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await settle()
        }

        try rename("Receipts", to: "Receipts 2026", following: "Plan.md", on: how == .here ? macA : macB)
        let text = "![](Receipts%202026/Taxes.pdf)\n" + (how == .onOtherMacWithAnEdit ? "\nMore\n" : "")
        if how == .onOtherMacWithAnEdit {
            try macB.write(text, "Plan.md")
        }
        await settle()
        #expect(macA.read("Plan.md") == text)
        try macA.write("corrected", "Receipts 2026/Taxes.pdf")
        await settle()
        #expect(pathsInShare(of: root).isEmpty)

        if how != .onOtherMacOnceTheShareEnded {
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await settle()
        }
        _ = try await shareFromMacA("Plan.md")
        await settle()
        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    @Test
    func aFileRenamedWhereMyOtherMacWroteAnotherPersonsLinkAnewStaysOut() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("other", "Receipts/Other.txt")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Receipts/Taxes.pdf)\n", "Plan.md")
        await settle()
        try rename("Receipts", to: "Receipts 2026", following: "Plan.md", on: macB)
        await settle()
        try macA.write("private", "Receipts 2026/Taxes.pdf")
        await settle()

        try rename("Receipts 2026/Taxes.pdf", to: "Receipts 2026/Return.pdf", following: "Plan.md", on: macA)
        await settle()

        #expect(macA.read("Plan.md") == "![](Receipts%202026/Return.pdf)\n")
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The link leads to nothing by then, as they deleted the picture: that's no sign that my other Mac put a new one in its place.
    @Test(arguments: [true, false], [true, false])
    func aFileWhereALinkToADeletedPictureLeadsStaysOutOnceItsFolderIsRenamed(isTheirs: Bool, withAnEdit: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("other", "Receipts/Other.txt")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        if isTheirs {
            participantAdds("theirs", at: "Receipts/map.png", to: root)
            try participantWrites("![](Receipts/map.png)\n", "Plan.md")
        } else {
            try macA.write("map", "Receipts/map.png")
            try macA.write("![](Receipts/map.png)\n", "Plan.md")
        }
        await settle()
        #expect(pathsInShare(of: root) == ["Receipts/map.png"])
        _ = try cloud.delete(#require(cloud.fileID("Receipts/map.png")))
        await settle()

        try rename("Receipts", to: "Receipts 2026", following: "Plan.md", on: macB)
        if withAnEdit {
            try macB.write("![](Receipts%202026/map.png)\n\nMore\n", "Plan.md")
        }
        await settle()
        try macA.write("private", "Receipts 2026/map.png")
        await settle()
        try await replace("Receipts 2026/map.png", on: macA, with: "newer")
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()

        #expect(macA.read("Plan.md")?.hasPrefix("![](Receipts%202026/map.png)\n") == true)
        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    @Test(arguments: [true, false], [true, false])
    func aPlainLinkOfAnotherPersonsBringsNoFileInOnceItsShown(isRenamed: Bool, onOtherMac: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("[Taxes](Taxes.pdf)\n", "Plan.md")
        await settle()
        let name = isRenamed ? "Return.pdf" : "Taxes.pdf"
        if isRenamed {
            try rename("Taxes.pdf", to: name, following: "Plan.md", on: onOtherMac ? macB : macA)
        }
        await settle()

        try macA.write("![Taxes](\(name))\n", "Plan.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// Theirs is `b.png`, which they added, and this person's own `a.png`. The other note's own `a.png` gets the same new name.
    @Test
    func anotherPersonsLinkStaysTheirsThoughAnotherNotesTakesItsNewName() async throws {
        try macA.write("![](a.png)\n", "Trips/Plan.md")
        try macA.write("mine", "Trips/a.png")
        try macA.write("![](a.png)\n", "Work/Other.md")
        try macA.write("another", "Work/a.png")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        participantAdds("theirs", at: "Trips/b.png", to: root)
        try participantWrites("![](a.png) ![](b.png)\n", "Trips/Plan.md")
        await settle()

        try rename("Work/a.png", to: "Work/c.png", following: "Work/Other.md", on: macA)
        try rename("Trips/b.png", to: "Trips/c.png", following: "Trips/Plan.md", on: macA)
        await settle()
        #expect(macA.read("Trips/Plan.md") == "![](a.png) ![](c.png)\n")
        _ = try await trash("Trips/c.png", on: macA)
        await settle()
        try macA.write("newer", "Trips/c.png")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == ["Trips/a.png"])
    }

    /// Only where it leads changes, as in a rename.
    @Test
    func aLinkAnotherPersonPointsAtAnotherFileBringsItNotIn() async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["map.png"])

        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        #expect(macA.read("Plan.md") == "![](Taxes.pdf)\n")
        #expect(parent(of: "Taxes.pdf") == nil)

        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        #expect(cloud.record(root)?.shareName != nil)
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    enum OwnLink: CaseIterable {
        case plainFirst
        case inCodeFirst
        case beforeItsFile
        case atOnce
    }

    /// In another folder.
    @Test(arguments: OwnLink.allCases)
    func aPictureNamedAsOneAnotherPersonAddedJoins(_ how: OwnLink) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("theirs", at: "image.png", to: root)
        try participantWrites("![](image.png)\n", "Plan.md")
        await settle()
        if how != .beforeItsFile {
            try macA.write("mine", "Photos/image.png")
        }

        let first: String? = switch how {
        case .plainFirst: "[mine](Photos/image.png)"
        case .inCodeFirst: "`![](Photos/image.png)`"
        case .beforeItsFile: "![](Photos/image.png)"
        case .atOnce: nil
        }
        if let first {
            try macA.write("![](image.png)\n\n\(first)\n", "Plan.md")
            await settle()
            try macA.write("mine", "Photos/image.png")
        }
        try macA.write("![](image.png)\n\n![](Photos/image.png)\n", "Plan.md")
        await settle()

        #expect(pathsInShare(of: root) == ["image.png", "Photos/image.png"])
    }

    /// Added only once the folder has its new name.
    @Test(arguments: [true, false])
    func aPictureThisPersonLinkedFirstJoinsThoughItsFolderIsRenamed(onOtherMac: Bool) async throws {
        try macA.write("![](Photos/map.png)\n", "Plan.md")
        try macA.write("other", "Photos/Other.txt")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()

        try rename("Photos", to: "Photos 2026", following: "Plan.md", on: onOtherMac ? macB : macA)
        await settle()
        try macA.write("map", "Photos 2026/map.png")
        await settle()

        #expect(pathsInShare(of: root) == ["Photos 2026/map.png"])
    }

    /// `takesLeftOut`: it's a copy of one another person named, trashed since.
    @Test(arguments: [true, false], [true, false])
    func aNewerVersionOfThisPersonsPictureJoins(takesLeftOut: Bool, isRenamed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        if takesLeftOut {
            try macA.write("map", "map.png")
        }
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        if takesLeftOut {
            try participantWrites("![](map.png)\n", "Plan.md")
            await settle()
        }
        try macA.write("map", "assets/map.png")
        try macA.write("![](assets/map.png)\n", "Plan.md")
        await settle()
        if takesLeftOut {
            _ = try await trash("map.png", on: macA)
        }

        let name = isRenamed ? "assets/photo.png" : "assets/map.png"
        if isRenamed {
            try rename("assets/map.png", to: name, following: "Plan.md", on: macA)
        }
        await settle()
        _ = try await trash(name, on: macA)
        await settle()
        try macA.write("newer map", name)
        await settle()

        #expect(macA.read("Plan.md") == "![](\(name))\n")
        #expect(pathsInShare(of: root) == [name])
    }
}
