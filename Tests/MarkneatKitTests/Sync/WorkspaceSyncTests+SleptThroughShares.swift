import Foundation
import Testing

@testable import MarkneatKit

/// A note shared, changed by someone else, and its share ended, all while Mac B is away.
extension WorkspaceSyncTests {
    enum SavedAgain: CaseIterable {
        case never
        case editedInItsShare
        case renamedInItsShare
        case editedSince
    }

    /// `again`: whether Mac A saves it over theirs. `isSecond`: Mac B knew of a share before that one.
    @Test(arguments: SavedAgain.allCases, [false, true])
    func aFileNamedInAShareThisDeviceNeverSawStaysOutOfItsOwn(_ again: SavedAgain, isSecond: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        if isSecond {
            let root = try await shareFromMacA("Plan.md")
            await settle()
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await settle()
        }

        let root = try await shareFromMacA("Plan.md")
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        await macA.sync()
        if again == .editedInItsShare {
            try macA.write("# My plan\n\n![](Taxes.pdf)\n", "Plan.md")
        } else if again == .renamedInItsShare {
            try macA.move("Plan.md", to: "Trip.md")
        }
        await macA.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        if again == .editedSince {
            try macA.write("# My plan\n\n![](Taxes.pdf)\n", "Plan.md")
            await macA.sync()
        }
        await settle()

        let shared = try await share(again == .renamedInItsShare ? "Trip.md" : "Plan.md", from: macB)
        await settle()
        #expect(shared == root)
        #expect(cloud.record(root)?.shareName != nil)
        #expect(contentsInShare(of: root).isEmpty)
    }

    @Test
    func aPictureThatWasInAShareThisDeviceNeverSawJoinsItsOwn() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try macA.write("map", "map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Plan.md")
        await macA.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()

        _ = try await share("Plan.md", from: macB)
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
    }

    /// Nothing tells whose the links of a version are but that Mac B had it before the share.
    @Test
    func aPictureShownBeforeAShareThisDeviceNeverSawJoinsItsOwn() async throws {
        try macA.write("map", "map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()

        _ = try await share("Plan.md", from: macB)
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
    }

    enum Opened: CaseIterable {
        case never
        case before
    }

    /// Mac B asks for the note before it has heard of that share. `sheet`: whether its share sheet was opened there before.
    @Test(arguments: Opened.allCases, [false, true])
    func aFileNamedInAShareStaysOutOfOneStartedRightOnWaking(sheet: Opened, editedSince: Bool) async throws {
        let root = try await sleepThroughAShare(editedSince: editedSince) {
            if sheet == .before {
                _ = await macB.sync.noteToShare(at: "Plan.md", in: .notes)
                await settle()
            }
        }
        if sheet == .before {
            await settle()
        }
        _ = try await share("Plan.md", from: macB)
        await settle()
        #expect(cloud.record(root)?.shareName != nil)
        #expect(contentsInShare(of: root).isEmpty)
    }

    /// Its new record says nothing of the share, in which nobody else linked anything.
    @Test(arguments: [false, true])
    func aPictureOfTheirOwnJoinsOnceItsNoteIsBackFromTheTrash(fromB: Bool) async throws {
        try macA.write("map", "map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Plan.md")
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        let trashed = try await trash("Plan.md", on: macA)
        await settle()
        try putBack(trashed, "Plan.md", on: macA)
        await settle()

        let again = try await share("Plan.md", from: fromB ? macB : macA)
        await settle()
        #expect(contentsInShare(of: again) == ["map"])
    }

    /// What isn't text would be read whole at each compare, for links it can't have.
    @Test
    func aPictureSomeoneElseAddsIsntFollowedAsANote() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0x0D])
        let picture = SyncPayloads.File(path: "photo.png", digest: SyncDigest.of(bytes), size: bytes.count)
        let id = SyncRecordID.make(.file, in: root.zone)
        cloud.plant(SyncRecord(
            id: id, type: .file, payload: SyncPayloads.encode(picture), content: .inline(bytes), parent: root.name, modifiedBy: .account("someone")
        ))
        try participantWrites("# Plan\n\n![](photo.png)\n", "Plan.md")
        await settle()
        #expect(macA.sync.store?.entry(id) != nil)
        #expect(macA.sync.store?.links(of: id) == nil)
    }

    /// Mac A shares `Plan.md`, someone names `Taxes.pdf` in it, and the share ends; `before` runs first.
    private func sleepThroughAShare(editedSince: Bool, before: () async -> Void) async throws -> SyncRecordID {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        await before()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        await macA.sync()
        await macA.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        if editedSince {
            try macA.write("# My plan\n\n![](Taxes.pdf)\n", "Plan.md")
            await macA.sync()
        }
        return root
    }
}
