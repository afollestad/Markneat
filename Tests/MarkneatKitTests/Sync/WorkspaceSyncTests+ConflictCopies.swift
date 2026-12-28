import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A version of a shared note kept beside it, shared by itself later.
extension WorkspaceSyncTests {
    /// Another person's version of `Plan.md`, which names a private file, kept beside this account's own, and its path.
    private func keepTheirs(settling: Bool = true) async throws -> String {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("taxes", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macA.write("# My plan\n", "Plan.md")
        try participantSaves(Data("# Their plan\n\n![](Taxes.pdf)\n".utf8), as: root)
        await macA.sync()
        if settling {
            await settle()
        }
        return try #require(macA.files().first { $0.value.contains("Their plan") && $0.key != "Plan.md" }?.key)
    }

    @Test(arguments: ["Mac A", "Mac B"])
    func aConflictCopyOfAnothersVersionBringsInNoFileTheyNamed(sharer: String) async throws {
        let copy = try await keepTheirs()
        let shared = try await share(copy, from: sharer == "Mac A" ? macA : macB)
        await settle()
        #expect(cloud.record(shared)?.shareName != nil)
        #expect(contentsInShare(of: shared).isEmpty)
    }

    /// Edited there since, so nothing but the record tells what it was.
    @Test
    func anEditedConflictCopyBringsInNoFileTheyNamed() async throws {
        let copy = try await keepTheirs()
        try macB.write("# Their plan, mine now\n\n![](Taxes.pdf)\n", copy)
        await settle()
        let shared = try await share(copy, from: macA)
        await settle()
        #expect(contentsInShare(of: shared).isEmpty)
    }

    /// Only the share sheet was opened, so nobody else ever had it.
    @Test
    func aConflictCopyOfANoteNeverSharedBringsInWhatItShows() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("map", "map.png")
        await settle()
        _ = try #require(await macA.sync.noteToShare(at: "Plan.md", in: .notes))
        await settle()
        try macB.write("# B plan\n\n![](map.png)\n", "Plan.md")
        await macB.sync()
        try macA.write("# A plan\n", "Plan.md")
        await settle()
        let copy = try #require(macA.files().first { $0.value.contains("map.png") && $0.key != "Plan.md" }?.key
            ?? macA.files().first { $0.key.contains("Conflict") }?.key)
        let shared = try await shareFromMacA(copy)
        await settle()
        #expect(contentsInShare(of: shared) == (macA.read(copy)?.contains("map.png") == true ? ["map"] : []))
    }

    /// A picture both changed is kept beside too, but holds no links to follow.
    @Test
    func aConflictCopyOfAPictureIsntReadForLinks() async throws {
        try macA.write("map", "map.png")
        try macA.write("![](map.png)\n", "Plan.md")
        await syncBoth()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        let picture = try #require(cloud.fileID("map.png"))
        try macA.write("my map", "map.png")
        try participantSaves(Data("their map".utf8), as: picture)
        await settle()
        let copy = try #require(macA.files().keys.first { $0.contains("map (") })
        let id = try #require(cloud.fileID(copy))
        #expect(macA.sync.store?.links(of: id) == nil)
    }

    enum Other: CaseIterable {
        case someone
        case ownMac
    }

    /// The person's own picture, which both versions of `Plan.md` show, and the copy's path.
    private func keepOneShowingMap(from other: Other) async throws -> String {
        try macA.write("map", "map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        switch other {
        case .someone:
            try participantSaves(Data("# Their plan\n\n![](map.png)\n".utf8), as: root)
        case .ownMac:
            try macB.write("# B plan\n\n![](map.png)\n", "Plan.md")
            await macB.sync()
        }
        try macA.write("# My plan\n\n![](map.png)\n", "Plan.md")
        await macA.sync()
        await settle()
        return try #require(macA.files().keys.first { $0.contains("(Conflict") })
    }

    @Test(arguments: Other.allCases, ["Mac A", "Mac B"])
    func aDeletedConflictCopyKeepsNoPictureOutOfAnotherNote(other: Other, sharer: String) async throws {
        let copy = try await keepOneShowingMap(from: other)
        _ = try await trash(copy, on: macA)
        await settle()
        try macA.write("# Trip\n\n![](map.png)\n", "Trip.md")
        await settle()
        let shared = try await share("Trip.md", from: sharer == "Mac A" ? macA : macB)
        await settle()
        #expect(contentsInShare(of: shared) == ["map"])
    }

    @Test(arguments: Other.allCases)
    func aConflictCopyBringsInThePersonsOwnPicture(other: Other) async throws {
        let copy = try await keepOneShowingMap(from: other)
        let shared = try await shareFromMacA(copy)
        await settle()
        #expect(contentsInShare(of: shared) == ["map"])
    }

    @Test
    func anEmptyConflictCopyKeepsNoNewNotesPicturesOut() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macA.write("# My plan\n", "Plan.md")
        try participantSaves(Data(), as: root)
        await macA.sync()
        #expect(macA.files().values.contains(""))
        await settle()

        // Mac B first hears of it once it shows its picture.
        try macA.write("", "Trip.md")
        await macA.sync()
        try macA.write("map", "map.png")
        try macA.write("# Trip\n\n![](map.png)\n", "Trip.md")
        await macA.sync()
        await settle()
        let shared = try await share("Trip.md", from: macB)
        await settle()
        #expect(contentsInShare(of: shared) == ["map"])
    }

    enum Late: CaseIterable {
        case putBack, duplicated, asTheEditIsRead
    }

    /// The copy gets its record once the original, edited since, no longer knows the picture they linked, and one of the
    /// person's own takes that name.
    @Test(arguments: Late.allCases)
    func aConflictCopyRecordedLateBringsInNoFileTheyNamed(late: Late) async throws {
        let theirs = "# Their plan\n\n![](assets/image.png)\n"
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try macA.write("# My plan\n", "Plan.md")
        let before = macA.sync.store?.entry(root)?.digest
        try participantSaves(Data(theirs.utf8), as: root)
        if late == .asTheEditIsRead {
            let version = try #require(cloud.record(root))
            let compare = Task { await macA.sync.reconcile(.notes) }
            try await waitUntil { self.macA.sync.store?.entry(root)?.digest != before }
            macA.sync.apply(SyncFetchedZone(zone: root.zone, changed: [version], deleted: []))
            await compare.value
        }
        await macA.sync()
        await settle()
        var copy = try #require(macA.files().first { $0.value == theirs && $0.key != "Plan.md" }?.key)
        if late != .asTheEditIsRead {
            try macA.write("# My plan, more\n", "Plan.md")
            await settle()
        }
        if late == .putBack {
            let trashed = try await trash(copy, on: macA)
            await settle()
            try putBack(trashed, copy, on: macA)
        } else if late == .duplicated {
            copy = "Final.md"
            try macA.write(theirs, copy)
        }
        await settle()

        try macA.write("private", "assets/image.png")
        try macA.write("![](assets/image.png)\n", "Diary.md")
        await settle()
        let shared = try await shareFromMacA(copy)
        await settle()
        #expect(contentsInShare(of: shared).isEmpty)
    }
}
