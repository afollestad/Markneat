import Foundation
import Testing

@testable import MarkneatKit

/// Another Mac's folder arriving where a file here holds its name, as an extensionless `Archive` beside its `Archive/`
/// made while a workspace was kept apart: the file keeps it, and the folder goes beside it, renamed on every Mac, with
/// what it holds and what comes for it later, rather than failing every fetch.
extension WorkspaceSyncTests {
    @Test(arguments: [false, true])
    func aFolderArrivingWhereAFileHoldsItsNameGoesBesideIt(inAFolderToo: Bool) async throws {
        let inner = inAFolderToo ? "Old/" : ""
        try macA.write("x\n", "Archive/" + inner + "X.md")
        await macA.sync()
        try macB.write("plain\n", "Archive")
        let resets = macB.transport.resets
        await macB.sync()
        #expect(macB.transport.resets == resets, "Nothing failed to apply")
        await macA.sync()
        await macB.sync()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Archive": "plain\n", "Archive 2/" + inner + "X.md": "x\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(isUpToDate(macB))
    }

    /// A, still to fetch the new name, adds more to its `Archive`, as a large folder's later batches do, once B's new name
    /// for it is agreed: B puts it in there too.
    @Test
    func aFolderBesideAFileTakesWhatComesForItOnceItsNameIsAgreed() async throws {
        try macA.write("x\n", "Archive/X.md")
        await macA.sync()
        try macB.write("plain\n", "Archive")
        await macB.sync()
        #expect(macB.files()["Archive 2/X.md"] == "x\n")

        try macA.write("y\n", "Archive/Y.md")
        try macA.write("z\n", "Archive/Sub/Z.md")
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        let resets = macB.transport.resets
        await macB.sync()
        #expect(macB.transport.resets == resets, "Nothing failed to apply")
        await macA.sync()
        await macB.sync()
        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Archive": "plain\n", "Archive 2/X.md": "x\n", "Archive 2/Y.md": "y\n",
            "Archive 2/Sub/Z.md": "z\n"
        ]
        for mac in [macA, macB] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Archive 2", "Archive 2/Sub"], "\(mac.name)")
        }
    }

    /// As above, with the folder inside renamed here since, not yet sent: what comes for it goes where it is now.
    @Test
    func aFolderBesideAFileTakesWhatComesForItWhereverItMovedSince() async throws {
        try macA.write("x\n", "Archive/Old/X.md")
        await macA.sync()
        try macB.write("plain\n", "Archive")
        await macB.sync()
        try macB.move("Archive 2/Old", to: "Archive 2/Older")
        await macB.sync.reconcile(.notes)

        try macA.write("y\n", "Archive/Old/Y.md")
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        await macB.sync.syncNow()
        await macA.sync()
        await macB.sync()
        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Archive": "plain\n", "Archive 2/Older/X.md": "x\n", "Archive 2/Older/Y.md": "y\n"]
        for mac in [macA, macB] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Archive 2", "Archive 2/Older"], "\(mac.name)")
        }
    }

    /// The free name beside the file isn't one another folder takes in the same fetch, which would join the two.
    @Test
    func aFolderBesideAFileTakesNoNameAnotherArrivingFolderHas() async throws {
        try macA.write("x\n", "Archive/X.md")
        try macA.write("y\n", "Archive 2/Y.md")
        await macA.sync()
        try macB.write("plain\n", "Archive")
        // `Archive` first, before `Archive 2` is on disk here.
        macB.transport.ordersDelivery = { records in
            let isArchive = { (record: SyncRecord) in SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload)?.path == "Archive" }
            return records.filter(isArchive) + records.filter { !isArchive($0) }
        }
        await macB.sync()
        await macA.sync()
        await macB.sync()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Archive": "plain\n", "Archive 3/X.md": "x\n", "Archive 2/Y.md": "y\n"]
        for mac in [macA, macB] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Archive 2", "Archive 3"], "\(mac.name)")
        }
    }

    /// A replaced the file with a folder of its name: the file's deletion makes way for the folder, which keeps its name.
    @Test
    func aFileReplacedByAFolderOfItsNameMakesWayForIt() async throws {
        try macA.write("plain\n", "Archive")
        await syncBoth()
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Archive"))
        try macA.write("x\n", "Archive/X.md")
        await macA.sync()
        await macB.sync()
        await macA.sync()

        for mac in [macA, macB] {
            #expect(mac.files() == ["Welcome.md": WelcomeTemplate.markdown, "Archive/X.md": "x\n"], "\(mac.name)")
            #expect(mac.folders() == ["Archive"], "\(mac.name)")
        }
        #expect(macB.trashed == ["Archive"])
    }

    /// A folder replaced here by a file of its name, before a compare, isn't moved as the folder when another Mac's move
    /// of the folder arrives: the file stays, and the folder is made where the move put it.
    @Test
    func aFileThatReplacedAFolderHereIsntMovedAsTheFolder() async throws {
        try macA.write("x\n", "Archive/X.md")
        await syncBoth()
        try macA.move("Archive", to: "Docs")
        await macA.sync()
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Archive"))
        try macB.write("plain\n", "Archive")

        await macB.sync.syncNow()
        #expect(macB.read("Archive") == "plain\n")
        #expect(macB.folders().contains("Docs"))
    }

    /// A, offline, made a folder `Archive` as B synced a file of that name: A puts the file beside its folder, and B, given
    /// both at once, moves its file there before the folder comes, so the two settle rather than renaming each other on.
    @Test
    func aFileGivingWayToAFolderOfItsNameMovesBeforeTheFolderComes() async throws {
        try macB.write("plain\n", "Archive")
        await macB.sync()
        try macA.write("x\n", "Archive/X.md")
        await macA.sync()
        #expect(macA.read("Archive 2") == "plain\n")

        for _ in 0..<2 {
            await macB.sync()
            await macA.sync()
        }
        for mac in [macA, macB] {
            #expect(mac.files() == ["Welcome.md": WelcomeTemplate.markdown, "Archive/X.md": "x\n", "Archive 2": "plain\n"], "\(mac.name)")
            #expect(mac.folders() == ["Archive"], "\(mac.name)")
        }
    }

    /// A put the file into a folder it then gave the file's name, as Finder's New Folder with Selection and a rename do:
    /// B's file can't leave its place for a folder inside itself, so the folder goes beside it and the file follows.
    @Test
    func aFileMovedIntoAFolderOfItsNameFollowsItBeside() async throws {
        try macA.write("plain\n", "Archive")
        await syncBoth()
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Selection"), withIntermediateDirectories: true)
        try macA.move("Archive", to: "Selection/Archive")
        try macA.move("Selection", to: "Archive")
        await macA.sync()
        await macB.sync()
        await macA.sync()

        #expect(!macB.sync.issues.contains { $0.contains("couldn't move") })
        for mac in [macA, macB] {
            #expect(mac.files() == ["Welcome.md": WelcomeTemplate.markdown, "Archive 2/Archive": "plain\n"], "\(mac.name)")
            #expect(mac.folders() == ["Archive 2"], "\(mac.name)")
        }
    }
}
