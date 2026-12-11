import Foundation
import Testing

@testable import MarkneatKit

extension SharedNotesSyncTests {
    /// As on real CloudKit, neither account is named to itself, so no version carries its editor's name (`editedOn`).
    @Test
    func eachMacListsANotesEditsByWhoMadeThemWithThisAccountsAsItsOwn() async throws {
        owner.namesItself = false
        world.server.cloud(for: "participant").namesItself = false
        try await share(permission: .readWrite)
        let macA = try world.mac("Mac A")
        let macP = try world.mac("Mac P")
        let macB = await world.addMac("Mac B", account: "owner")
        #expect(await world.settle())
        let edits = { (mac: SyncTestMac) in
            mac.sync.shareEdits(ofNoteAt: "plan.md", in: .notes).map { $0.isCurrentUser ? "You" : $0.name ?? "?" }
        }
        #expect(edits(macA) == ["You"], "The last edit before it was shared")
        #expect(edits(macB) == ["You"])
        #expect(edits(macP) == ["Owner Appleseed"])

        owner.tick(60)
        try macP.write("# Plan\nTheirs\n", "Plan.md")
        #expect(await world.settle())
        owner.tick(60)
        try macB.write("# Plan\nTheirs\nMine\n", "Plan.md")
        #expect(await world.settle())

        #expect(edits(macA) == ["You", "Participant Appleseed", "You"])
        #expect(edits(macB) == ["You", "Participant Appleseed", "You"])
        #expect(edits(macP) == ["Owner Appleseed", "You", "Owner Appleseed"])
        let latest = try #require(macP.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).first)

        owner.tick(60)
        try macA.write("# Plan\nTheirs\nMine\nAgain\n", "Plan.md")
        #expect(await world.settle())
        #expect(edits(macA) == ["You", "Participant Appleseed", "You"], "One person's run of edits reads as one")
        #expect(edits(macP) == ["Owner Appleseed", "You", "Owner Appleseed"])
        #expect(macP.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).first?.date ?? .distantPast > latest.date)
    }

    @Test
    func anEditHeldForUnsavedEditsIsListedOnceItApplies() async throws {
        try await share(permission: .readWrite)
        let macA = try world.mac("Mac A")
        let macP = try world.mac("Mac P")
        macA.host.unsaved.insert(macA.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)
        try macP.write("# Plan\nTheirs\n", "Plan.md")
        await macP.sync()
        await macA.sync()
        #expect(macA.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).count == 1)

        macA.host.unsaved = []
        await macA.sync.syncNow()

        #expect(macA.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).map(\.name) == ["Participant Appleseed", "Owner Appleseed"])
    }

    /// Unseen, the share's end reaches the Mac only as another share's record name on the note's next version.
    @Test(arguments: [true, false])
    func aNoteSharedAgainListsOnlyTheEditsSinceAndItsLastBefore(endSeen: Bool) async throws {
        let root = try await share(permission: .readWrite)
        let macA = try world.mac("Mac A")
        let macP = try world.mac("Mac P")
        try macP.write("# Plan\nTheirs\n", "Plan.md")
        #expect(await world.settle())
        #expect(macA.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).count == 2)

        try owner.stopSharing(#require(owner.record(root)?.shareName))
        if endSeen {
            #expect(await world.settle())
            try macA.write("# Plan\nMine\n", "Plan.md")
            #expect(await world.settle())
        }
        _ = try #require(owner.share(root))
        #expect(await world.settle())

        let edits = macA.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes)
        #expect(edits.map(\.isCurrentUser) == [true])
    }

    @Test
    func signingOutListsNoEdits() async throws {
        try await share()
        let macA = try world.mac("Mac A")
        #expect(macA.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).count == 1)

        owner.account = nil
        await macA.sync.connect()

        #expect(macA.sync.status == .signedOut)
        #expect(macA.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).isEmpty)
    }

    @Test
    func editsReadAsThisMacsClockHasIt() async throws {
        try await share(permission: .readWrite)
        let macA = try world.mac("Mac A")
        let macP = try world.mac("Mac P")
        macP.clockOffset = 600
        // A save of its own measures how far its clock runs ahead.
        try macP.write("Mine\n", "Mine.md")
        #expect(await world.settle())
        try macA.write("# Plan\nMore\n", "Plan.md")
        #expect(await world.settle())

        let edit = try #require(macP.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).first)
        #expect(abs(edit.date.timeIntervalSince(owner.now().addingTimeInterval(600))) < 5)
    }
}
