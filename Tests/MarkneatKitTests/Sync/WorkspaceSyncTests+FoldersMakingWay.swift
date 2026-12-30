import Foundation
import Testing

@testable import MarkneatKit

/// Folders whose moves go to places others there are still to leave.
extension WorkspaceSyncTests {
    @Test(arguments: ["Sub", "Plans"])
    func aFolderPutInOneThatThenTakesItsNameKeepsItsNotesApart(sub: String) async throws {
        try await writeHomeAndWork()
        try macB.write("new\n", "Home/New.md")
        if sub != "Sub" {
            try move("Home/Sub", to: "Home/\(sub)", on: macA)
        }
        try move("Home", to: "Work/Home", on: macA)
        try move("Work", to: "Home", on: macA)
        await macA.sync()
        try await settle(
            [macB, macA],
            on: [
                "Home/Work.md": "work\n", "Home/Home/Note.md": "note\n", "Home/Home/Kept.md": "kept\n", "Home/Home/New.md": "new\n",
                "Home/Home/\(sub)/Plan.md": "plan\n"
            ],
            folders: ["Home", "Home/Home", "Home/Home/\(sub)"]
        )
    }

    /// B's new note is in no record yet, so it goes only where the folder it's in does.
    @Test
    func foldersThatSwapNamesTakeANewNoteAlong() async throws {
        try await writeHomeAndWork()
        try macB.write("new\n", "Home/New.md")
        try move("Home", to: "Aside", on: macA)
        try move("Work", to: "Home", on: macA)
        try move("Aside", to: "Work", on: macA)
        await sendFolders(from: macA)
        try await settle(
            [macB, macA],
            on: ["Home/Work.md": "work\n", "Work/Note.md": "note\n", "Work/Kept.md": "kept\n", "Work/New.md": "new\n", "Work/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Work", "Work/Sub"]
        )
    }

    /// A is told of one rename at a time, and `Sub`, where it was, differs in nothing, though others took it along with one.
    @Test(arguments: [["Work", "Home"], ["Home", "Work"]])
    func aFolderStaysWhereItWasAsTheOneItWasInSwapsNamesWithAnother(sent: [String]) async throws {
        try await writeHomeAndWork()
        try move("Home", to: "Aside", on: macA)
        try move("Work", to: "Home", on: macA)
        try move("Aside", to: "Work", on: macA)
        try move("Work/Sub", to: "Home/Sub", on: macA)
        for folder in sent {
            try await sendOnly(folder, from: macA)
        }
        try await settle(
            [macB, macA],
            on: ["Home/Work.md": "work\n", "Home/Sub/Plan.md": "plan\n", "Work/Note.md": "note\n", "Work/Kept.md": "kept\n"],
            folders: ["Home", "Home/Sub", "Work"]
        )
    }

    /// B can't tell yet that the folder in the way is to leave.
    @Test(arguments: ["Home/Sub", "Work"])
    func foldersThatSwapNamesHalfSentStayApart(sent: String) async throws {
        try await writeHomeAndWork()
        try move("Home/Sub", to: "Aside", on: macA)
        try move("Work", to: "Home/Sub", on: macA)
        try move("Aside", to: "Work", on: macA)
        try await sendOnly(sent, from: macA)
        try await settle(
            [macB, macA],
            on: ["Home/Sub/Work.md": "work\n", "Work/Plan.md": "plan\n", "Home/Note.md": "note\n", "Home/Kept.md": "kept\n"],
            folders: ["Home", "Home/Sub", "Work"]
        )
    }

    /// B already has an empty folder where A puts one.
    @Test
    func aFolderPutWhereAnotherMacMadeOneJoinsIt() async throws {
        try await writeHomeAndWork()
        try makeEmptyFolder("Home/Home", on: macB)
        try move("Home", to: "Work/Home", on: macA)
        try move("Work", to: "Home", on: macA)
        await sendFolders(from: macA)
        try await settle(
            [macB, macA],
            on: ["Home/Work.md": "work\n", "Home/Home/Note.md": "note\n", "Home/Home/Kept.md": "kept\n", "Home/Home/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Home/Home", "Home/Home/Sub"]
        )
    }

    @Test
    func aFolderThatTakesTheNameOfTheOneItWasInHoldsThatOne() async throws {
        try await writeHomeAndWork()
        try move("Home/Sub", to: "Aside", on: macA)
        try move("Home", to: "Aside/Sub", on: macA)
        try move("Aside", to: "Home", on: macA)
        await sendFolders(from: macA)
        try await settle(
            [macB, macA], on: ["Home/Plan.md": "plan\n", "Home/Sub/Note.md": "note\n", "Home/Sub/Kept.md": "kept\n", "Work/Work.md": "work\n"],
            folders: ["Home", "Home/Sub", "Work"]
        )
    }

    /// B has `Sub` leave the renamed folder before `Work` takes its place there, though `Sub`'s own path stays the same.
    @Test
    func aFolderTakesThePlaceOfOneMovedBackOutOfARenamedFolder() async throws {
        try await writeHomeAndWork()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        await sendFolders(from: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        try move("Work", to: "Trip/Sub", on: macA)
        await sendFolders(from: macA)
        try await settle(
            [macB, macA],
            on: ["Home/Sub/Plan.md": "plan\n", "Trip/Sub/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n"],
            folders: ["Home", "Home/Sub", "Trip", "Trip/Sub"]
        )
    }

    /// A puts B's folders in one it renamed while offline, and hears first of the one taking the other's place.
    @Test
    func aFolderInOneRenamedHereTakesThePlaceOfOneRenamedThere() async throws {
        try await writeHomeAndWork()
        try move("Home/Sub", to: "Home/Plans", on: macB)
        try move("Work", to: "Home/Sub", on: macB)
        await sendFolders(from: macB)
        try move("Home", to: "Trip", on: macA)
        macA.transport.ordersDelivery = Self.lastPathsFirst
        try await settle(
            [macA, macB],
            on: ["Trip/Plans/Plan.md": "plan\n", "Trip/Sub/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n"],
            folders: ["Trip", "Trip/Plans", "Trip/Sub"]
        )
    }

    /// The same for two notes.
    @Test
    func aNoteInAFolderRenamedHereTakesTheNameOfOneRenamedThere() async throws {
        try await writeHome()
        try move("Home/Note.md", to: "Home/Final.md", on: macB)
        try move("Home/Kept.md", to: "Home/Note.md", on: macB)
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try move("Home", to: "Trip", on: macA)
        macA.transport.ordersDelivery = Self.lastPathsFirst
        try await settle(
            [macA, macB], on: ["Trip/Final.md": "note\n", "Trip/Note.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"], folders: ["Trip", "Trip/Sub"]
        )
    }

    /// B's folders trade places, or go one into the other, in one that A renamed while offline.
    @Test(arguments: [true, false])
    func foldersThatTradePlacesInOneRenamedHereKeepTheirNotesApart(swapped: Bool) async throws {
        try macA.write("work\n", "Home/Work/Work.md")
        try await writeHome()
        try move("Home/Sub", to: "Aside", on: macB)
        try move("Home/Work", to: "Home/Sub", on: macB)
        try move("Aside", to: swapped ? "Home/Work" : "Home/Sub/Work", on: macB)
        await sendFolders(from: macB)
        try move("Home", to: "Trip", on: macA)
        let plans = swapped ? "Trip/Work" : "Trip/Sub/Work"
        try await settle(
            [macA, macB],
            on: ["Trip/Sub/Work.md": "work\n", "\(plans)/Plan.md": "plan\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n"],
            folders: ["Trip", "Trip/Sub", plans]
        )
    }

    /// Each of `All`'s folders moves with it first, to a place its own version doesn't name.
    @Test(arguments: [true, false])
    func aFolderTakesTheNameOfAnotherInOneThatIsRenamed(lastFirst: Bool) async throws {
        try macA.write("work\n", "All/Work/Work.md")
        try macA.write("plan\n", "All/Home/Sub/Plan.md")
        await syncBoth()
        try move("All/Home", to: "All/New", on: macA)
        try move("All/Work", to: "All/Home", on: macA)
        try move("All", to: "Trip", on: macA)
        await sendFolders(from: macA)
        macB.transport.ordersDelivery = { lastFirst ? Self.lastPathsFirst($0) : Self.lastPathsFirst($0).reversed() }
        try await settle(
            [macB, macA], on: ["Trip/Home/Work.md": "work\n", "Trip/New/Sub/Plan.md": "plan\n"],
            folders: ["Trip", "Trip/Home", "Trip/New", "Trip/New/Sub"]
        )
    }

    /// B's move of `Sub` wins: A's would leave it in the folder B put inside it.
    @Test
    func aFolderRenamedHereTakesTheNameOfTheOneItWasInAsAnotherMacHasIt() async throws {
        try await writeHomeAndWork()
        try move("Home/Sub", to: "Aside", on: macB)
        try move("Home", to: "Aside/Sub", on: macB)
        try move("Aside", to: "Home", on: macB)
        await sendFolders(from: macB)
        try move("Home/Sub", to: "Home/Plans", on: macA)
        try await settle(
            [macA, macB], on: ["Home/Plan.md": "plan\n", "Home/Sub/Note.md": "note\n", "Home/Sub/Kept.md": "kept\n", "Work/Work.md": "work\n"],
            folders: ["Home", "Home/Sub", "Work"]
        )
    }

    /// What's in the folder put aside goes along to a name no Mac knows, which isn't A having moved it.
    @Test(arguments: ["Sub", "Plans"])
    func aFolderInOneRenamedHereThatTakesTheNameOfTheOneItWasInHoldsThatOne(sub: String) async throws {
        try macA.write("note\n", "All/Home/Note.md")
        try macA.write("plan\n", "All/Home/Sub/Plan.md")
        await syncBoth()
        try move("All/Home/Sub", to: "All/Aside", on: macB)
        try move("All/Home", to: "All/Aside/\(sub)", on: macB)
        try move("All/Aside", to: "All/Home", on: macB)
        await sendFolders(from: macB)
        try move("All", to: "Trip", on: macA)
        try await settle(
            [macA, macB], on: ["Trip/Home/Plan.md": "plan\n", "Trip/Home/\(sub)/Note.md": "note\n"],
            folders: ["Trip", "Trip/Home", "Trip/Home/\(sub)"]
        )
    }

    private func writeHomeAndWork() async throws {
        try macA.write("work\n", "Work/Work.md")
        try await writeHome()
    }

    private static func lastPathsFirst(_ records: [SyncRecord]) -> [SyncRecord] {
        records.sorted { (WorkspaceSync.path(of: $0) ?? "") > (WorkspaceSync.path(of: $1) ?? "") }
    }
}
