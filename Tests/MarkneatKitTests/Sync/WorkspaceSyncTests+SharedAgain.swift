import Foundation
import Testing

@testable import MarkneatKit

/// A note shared, then not, then shared again.
extension WorkspaceSyncTests {
    private func shareThenStop() async throws -> SyncRecordID {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        return root
    }

    /// Mac B shares it again without the picture Mac A added since, and someone links that name, before Mac A syncs.
    /// `sharesTwice`: Mac B stops that share too, then makes another.
    @Test(arguments: [false, true], [false, true])
    func aPictureAddedBetweenSharesStaysOutOfTheNextMyOtherMacMakes(addsTheirs: Bool, sharesTwice: Bool) async throws {
        let root = try await shareThenStop()
        try macA.write("private", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await settle()
        try macB.write("# Plan\n", "Trip/Plan.md")
        await macB.sync()
        _ = try await share("Trip/Plan.md", from: macB)
        if addsTheirs {
            participantAdds("theirs", at: "Trip/image.png", to: root)
        }
        try participantWrites("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macB.sync()
        if sharesTwice {
            await macB.sync()
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await macB.sync()
            _ = try await share("Trip/Plan.md", from: macB)
        }
        await macA.sync()
        await settle()

        #expect(!contentsInShare(of: root).contains("private"))
    }

    /// Mac A adds it before it hears of that share.
    @Test
    func aPictureAddedBeforeTheNextShareMyOtherMacMakesArrivesJoins() async throws {
        let root = try await shareThenStop()
        _ = try await share("Trip/Plan.md", from: macB)
        try macA.write("mine", "Trip/photo.png")
        try macA.write("# Plan\n\n![](photo.png)\n", "Trip/Plan.md")
        await macA.sync.reconcile(.notes)
        await settle()

        #expect(contentsInShare(of: root) == ["mine"])
    }

    /// `seemsToFail`: iCloud makes the share though Mac A hears otherwise.
    @Test(arguments: [false, true])
    func aPictureAddedBetweenSharesJoinsTheNextMadeHere(seemsToFail: Bool) async throws {
        let root = try await shareThenStop()
        try macA.write("mine", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        _ = try? await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { note in
            _ = try shareLikeTheService(note)
            if seemsToFail {
                throw CancellationError()
            }
        }
        if !seemsToFail {
            try participantWrites("# Their plan\n\n![](image.png)\n", "Trip/Plan.md")
        }
        await settle()

        #expect(contentsInShare(of: root) == ["mine"])
    }

    /// Named by someone in the first share, before there was such a file. `during`: the file comes while Mac B's share lasts.
    @Test(arguments: [false, true])
    func aFileSomeoneNamedInTheShareBeforeStaysOutOfTheNextOnes(during: Bool) async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Trip/Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await share("Trip/Plan.md", from: macB)
        await settle()
        if during {
            try macA.write("private", "Trip/Taxes.pdf")
            await settle()
        }
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        try macA.write("private", "Trip/Taxes.pdf")
        await settle()
        _ = try await shareFromMacA("Trip/Plan.md")
        await settle()

        #expect(contentsInShare(of: root).isEmpty)
    }

    /// Mac A hears of the next share only, and puts back the link it took out.
    @Test
    func aFileKeptOutOfAShareStaysOutOfTheOneThatReplacesIt() async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        try macA.write("private", "Trip/Taxes.pdf")
        await settle()
        let linked = "# Plan\n\n![](Taxes.pdf)\n"
        try participantWrites(linked, "Trip/Plan.md")
        await settle()
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macB.sync()
        _ = try await share("Trip/Plan.md", from: macB)
        await settle()
        try macA.write(linked, "Trip/Plan.md")
        await settle()

        #expect(contentsInShare(of: root).isEmpty)
    }

    /// Mac A was asleep as the share ended and Mac B made the next.
    @Test
    func aPictureAddedAsAShareReplacesAnotherJoins() async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macB.sync()
        _ = try await share("Trip/Plan.md", from: macB)
        try macA.write("mine", "Trip/photo.png")
        try macA.write("# Plan\n\n![](photo.png)\n", "Trip/Plan.md")
        let shared = try #require(cloud.record(root))
        macA.sync.apply(SyncFetchedZone(zone: root.zone, changed: [shared], deleted: []))
        await settle()

        #expect(contentsInShare(of: root) == ["mine"])
    }

    /// The phone's note is locked as the next share arrives.
    @Test
    func aFileKeptOutOfALockedNotesShareStaysOutOfTheNext() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        let linked = "Plan\n\n![](Taxes.pdf)\n"
        try participantSaves(LockedNoteEnvelope.seal(Data(linked.utf8), with: key), as: root)
        await phone.sync()
        try seal("Plan\n", on: phone, with: key)
        await phone.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        for mac in [tablet, phone, tablet] {
            await mac.sync()
        }
        keys.removeAll()
        try await share(on: tablet, NoteKeyring([key]))
        await phone.sync()
        await unlock(phone, keys, with: key)
        try seal(linked, on: phone, with: key)
        await phone.sync()
        await phone.sync()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }
}
