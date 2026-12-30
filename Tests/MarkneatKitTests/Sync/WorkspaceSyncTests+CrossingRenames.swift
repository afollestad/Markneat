import Foundation
import Testing

@testable import MarkneatKit

/// Renames on one Mac that cross another's of the same folder, meet it half sent, or give a second folder its new name.
extension WorkspaceSyncTests {
    /// B has the folder's new name, but not yet the notes' versions under it.
    @Test(arguments: ["Trip", "Plans"])
    func aNoteRenamedBeforeItsFoldersRenameIsAllSentKeepsItsNewName(folder: String) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try await sendOnly("Trip", from: macA)
        if folder == "Trip" {
            try makeEmptyFolder("Home", on: macA)
        }
        await macB.sync()
        if folder != "Trip" {
            try move("Trip", to: folder, on: macB)
        }
        try move("\(folder)/Note.md", to: "\(folder)/Renamed.md", on: macB)
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try await settle(
            [macA, macB], on: ["\(folder)/Renamed.md": "note\n", "\(folder)/Kept.md": "kept\n", "\(folder)/Sub/Plan.md": "plan\n"],
            folders: Set([folder, "\(folder)/Sub"] + (folder == "Trip" ? ["Home"] : []))
        )
    }

    /// B moves the note where A has a folder by the old name; or, not having heard, only renames it there.
    @Test(arguments: [true, false])
    func aNoteAtTheOldNameOfAFolderHalfSentGoesWhereItsMacMeant(heard: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        if heard {
            try makeEmptyFolder("Home", on: macA)
            await sendFolders(from: macA)
            await macB.sync()
            try move("Trip/Note.md", to: "Home/Renamed.md", on: macB)
        } else {
            try await sendOnly("Trip", from: macA)
            try makeEmptyFolder("Home", on: macA)
            try move("Home/Note.md", to: "Home/Renamed.md", on: macB)
        }
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try await settle(
            [macA, macB], on: ["\(heard ? "Home" : "Trip")/Renamed.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// A renamed the folder around both, not having heard of either.
    @Test
    func aNoteRenamedInASubfolderRenamedTooKeepsItsName() async throws {
        try await writeHome()
        try move("Home/Sub", to: "Home/Plans", on: macB)
        try move("Home/Plans/Plan.md", to: "Home/Plans/New.md", on: macB)
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try move("Home", to: "Trip", on: macA)
        try await settle(
            [macA, macB], on: ["Trip/Plans/New.md": "plan\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n"],
            folders: ["Trip", "Trip/Plans"]
        )
    }

    /// A, not having heard that B renamed `Home` to `Old`, makes its own `Old`, or gives that name to another folder it has;
    /// and hears before it sends that, or after.
    @Test(arguments: ["Home/Note.md", "Home/Sub", nil], [(hasNotes: false, isSent: true), (true, true), (true, false)])
    func aFolderRenamedToTheNameOfOneMadeHereJoinsIt(renamed: String?, made: (hasNotes: Bool, isSent: Bool)) async throws {
        let (hasNotes, isSent) = made
        if hasNotes {
            // B's, as a folder A made would count as put there by A anyway.
            try macB.write("work\n", "Work/Work.md")
            await syncBoth()
        }
        try await writeHome()
        try move("Home", to: "Old", on: macB)
        await macB.sync()
        if let renamed {
            try move(renamed, to: renamed == "Home/Sub" ? "Home/Plans" : "Home/New.md", on: macA)
        }
        if hasNotes {
            try move("Work", to: "Old", on: macA)
        } else {
            try makeEmptyFolder("Old", on: macA)
        }
        if isSent {
            await macA.sync.reconcile(.notes)
            macA.transport.sendBatch()
        }
        let (note, sub) = (renamed == "Home/Note.md" ? "New" : "Note", renamed == "Home/Sub" ? "Plans" : "Sub")
        var files = ["Old/\(note).md": "note\n", "Old/Kept.md": "kept\n", "Old/\(sub)/Plan.md": "plan\n"]
        files["Old/Work.md"] = hasNotes ? "work\n" : nil
        try await settle([macB, macA], on: files, folders: ["Old", "Old/\(sub)"])
    }

    /// Which note keeps the name follows from their record IDs.
    @Test(arguments: [true, false])
    func foldersGivenOneNameThatHoldTheSameNamesKeepEveryNote(isSent: Bool) async throws {
        for _ in 0..<4 {
            let cloud = SyncTestCloud()
            let macs = ["A", "B"].map { SyncTestMac(cloud: cloud, name: "Mac \($0)") }
            defer { macs.forEach { $0.cleanUp() } }
            for mac in macs {
                await mac.start()
            }
            try macs[1].write("note\n", "Home/Note.md")
            try macs[1].write("plan\n", "Home/Sub/Plan.md")
            try macs[1].write("work\n", "Work/Note.md")
            try macs[1].write("other\n", "Work/Sub/Other.md")
            await macs[1].sync()
            await macs[0].sync()

            try move("Home", to: "Old", on: macs[1])
            await macs[1].sync()
            try move("Work", to: "Old", on: macs[0])
            if isSent {
                await macs[0].sync.reconcile(.notes)
                macs[0].transport.sendBatch()
            }
            for mac in macs + macs + macs {
                await mac.sync()
            }

            let files = macs[0].files()
            #expect(files.keys.sorted() == ["Old/Note 2.md", "Old/Note.md", "Old/Sub/Other.md", "Old/Sub/Plan.md", "Welcome.md"])
            #expect(files.values.sorted() == ["note\n", "other\n", "plan\n", "work\n", WelcomeTemplate.markdown].sorted())
            #expect(macs[1].files() == files)
            #expect(macs[1].folders() == macs[0].folders())
        }
    }
}
