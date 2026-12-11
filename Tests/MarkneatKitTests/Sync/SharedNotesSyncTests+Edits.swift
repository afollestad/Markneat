import Foundation
import Testing

@testable import MarkneatKit

extension SharedNotesSyncTests {
    /// As on real CloudKit, neither account is named to itself, and these Macs have no login name, so only the share names
    /// anyone.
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

    /// As CloudKit names Managed Apple Accounts to no one, themselves included, and an owner to no one on their own Macs.
    @Test(arguments: [true, false])
    func peopleICloudNamesToNoOneReadAsTheirLoginAccountsNames(namedByICloud: Bool) async throws {
        owner.namesItself = false
        owner.unnamedAccounts = namedByICloud ? [] : ["owner", "participant"]
        world.server.cloud(for: "participant").namesItself = namedByICloud
        let macA = await world.addMac("Mac A", account: "owner", personName: "Owner Login")
        await world.addMac("Mac P", account: "participant", personName: "Participant Login")
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let ownersName = namedByICloud ? "Owner Appleseed" : "Owner Login"
        let edits = { (mac: SyncTestMac) in
            mac.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).map { $0.isCurrentUser ? "You" : $0.name ?? "?" }
        }
        let participantsName = namedByICloud ? "Participant Appleseed" : "Participant Login"
        #expect(macP.sync.receivedNote(at: "Plan.md", in: .notes)?.ownerName == ownersName)
        #expect(macA.sync.shareableNote(at: "Plan.md", in: .notes)?.editor == "Owner Login", "What the share service stamps")

        try macP.write("# Plan\nTheirs\n", "Plan.md")
        #expect(await world.settle())
        await macP.restart()
        #expect(await world.settle())

        let members = macA.sync.sharedNotes[.notes]?["Plan.md"]?.members ?? []
        #expect(members.map(\.name) == [nil, participantsName], "iCloud names the owner to no one on their own Macs")
        #expect(edits(macA) == [participantsName, "You"])
        #expect(macP.sync.receivedNote(at: "Plan.md", in: .notes)?.members.map(\.name) == [ownersName, namedByICloud ? participantsName : nil])
        #expect(edits(macP) == ["You", ownersName])
        #expect(macP.sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).map(\.isOwner) == [false, true])
    }

    /// Mac Q first fetches the note after the owner's edit, past the version that started the share.
    @Test
    func theOwnersEditsCarryTheirLoginAccountsName() async throws {
        owner.namesItself = false
        owner.unnamedAccounts = ["owner"]
        let macA = await world.addMac("Mac A", account: "owner", personName: "Owner Login")
        try await share(permission: .readWrite)
        try macA.write("# Plan\nMore\n", "Plan.md")
        #expect(await world.settle())

        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())

        #expect(macQ.sync.receivedNote(at: "Plan.md", in: .notes)?.ownerName == "Owner Login")
    }

    @Test
    func aRenameAloneNamesWhoMadeIt() async throws {
        owner.unnamedAccounts = ["participant"]
        world.server.cloud(for: "participant").namesItself = false
        await world.addMac("Mac P", account: "participant", personName: "Participant Login")
        try await share(permission: .readWrite)
        let macA = try world.mac("Mac A")
        let macP = try world.mac("Mac P")
        #expect(macA.sync.sharedNotes[.notes]?["Plan.md"]?.members.map(\.name) == ["Owner Appleseed", nil])

        try macP.move("Plan.md", to: "Trip.md")
        #expect(await world.settle())

        #expect(macA.sync.sharedNotes[.notes]?["Trip.md"]?.members.map(\.name) == ["Owner Appleseed", "Participant Login"])
    }

    @Test
    func aParticipantsConflictCopyOnTheOwnersMacIsNamedForThem() async throws {
        try await share(permission: .readWrite)
        let macA = try world.mac("Mac A")
        let macP = try world.mac("Mac P")
        try macP.write("# Plan\nP\n", "Plan.md")
        try macA.write("# Plan\nA\n", "Plan.md")
        await macP.sync()
        await macA.sync()

        #expect(macA.read("Plan (Conflict from Participant Appleseed).md") == "# Plan\nP\n")
    }

    @Test
    func anOwnersConflictBetweenTheirOwnMacsNamesNoPerson() async throws {
        owner.namesItself = false
        let macA = await world.addMac("Mac A", account: "owner", personName: "Owner Login")
        let macB = await world.addMac("Mac B", account: "owner", personName: "Owner Login")
        try await share(permission: .readWrite)
        try macA.write("# Plan\nA\n", "Plan.md")
        try macB.write("# Plan\nB\n", "Plan.md")
        await macA.sync()
        await macB.sync()

        #expect(macB.read("Plan (Conflict from another device).md") == "# Plan\nA\n")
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
