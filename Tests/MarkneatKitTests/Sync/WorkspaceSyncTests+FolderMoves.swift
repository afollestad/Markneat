import Foundation
import Testing

@testable import MarkneatKit

/// Another Mac's folder moves arriving together, or with versions from a Mac that hadn't seen them: what moved, moved
/// back, or was made at a name another left ends where the Mac that made it put it, with nothing left behind.
extension WorkspaceSyncTests {
    /// C's edit goes out before C fetches A's move of its folder, and conflicts: applied first, A's version moves the note
    /// into a new folder at the moved one's place, and the folder's own move then brings the rest, leaving nothing behind,
    /// whether the note is in the folder or a folder inside it.
    @Test(arguments: ["Note.md", "Sub/x.md"])
    func aFolderMoveArrivingAfterAConflictMovedOneOfItsFilesLeavesNothingBehind(edited: String) async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("v1\n", "Folder/Note.md")
        try macA.write("other\n", "Folder/Other.md")
        try macA.write("v1\n", "Folder/Sub/x.md")
        try macA.write("y\n", "Folder/Sub/y.md")
        await syncBoth()
        await macC.sync()

        try macC.write("C's own\n", "Folder/.hidden")
        try macA.move("Folder", to: "Moved")
        await macA.sync()
        try macC.write("v2\n", "Folder/\(edited)")
        await macC.sync.reconcile(.notes)
        macC.transport.sendBatch()
        #expect(macC.read("Moved/\(edited)") == "v2\n", "Moved by A's version, which conflicted")
        for _ in 0..<2 {
            await macC.sync()
            await macA.sync()
            await macB.sync()
        }

        var expected = ["Welcome.md": WelcomeTemplate.markdown, "Moved/Note.md": "v1\n", "Moved/Other.md": "other\n", "Moved/Sub/x.md": "v1\n"]
        expected["Moved/Sub/y.md"] = "y\n"
        expected["Moved/\(edited)"] = "v2\n"
        for mac in [macA, macB, macC] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Moved", "Moved/Sub"], "\(mac.name)")
        }
        #expect(macC.trashed == ["Folder"], "Emptied, it goes to the Trash")
        #expect(macC.read("Moved/.hidden") == "C's own\n", "A hidden file moves with the rest, as with the folder's own move")
    }

    /// B, asleep, finds two of A's changes at once: the folder moved, beside or into another, and the note moved back into
    /// a new folder at its old name. The move back stands whichever folder arrives first, and however their records' IDs
    /// sort, which decides which of two folders claiming one path keeps it.
    @Test(arguments: [false, true], ["Old", "Archive/Drafts"])
    func aNoteMovedBackIntoAFolderMadeAgainAtItsOldNameGoesThere(newFolderFirst: Bool, movedTo: String) async throws {
        for _ in 0..<6 {
            try await whileBSleeps(
                before: { mac in
                    try mac.write("note\n", "Drafts/Note.md")
                    try mac.write("other\n", "Drafts/Other.md")
                    try mac.write("kept\n", "Archive/Kept.md")
                },
                changes: [
                    { try $0.move("Drafts", to: movedTo) },
                    { mac in
                        try FileManager.default.createDirectory(at: mac.folder().appendingPathComponent("Drafts"), withIntermediateDirectories: false)
                        try mac.move("\(movedTo)/Note.md", to: "Drafts/Note.md")
                    }
                ],
                deliveredFirst: newFolderFirst ? { Self.place(of: $0) == "Drafts" } : nil,
                expected: ["Drafts/Note.md": "note\n", "\(movedTo)/Other.md": "other\n", "Archive/Kept.md": "kept\n"],
                folders: ["Drafts", "Archive", movedTo]
            )
        }
    }

    /// As above with a folder moved back: it goes into the new folder, which arrives in the same fetch, after it.
    @Test
    func aFolderMovedBackIntoAFolderMadeAgainAtItsOldNameGoesThere() async throws {
        try await whileBSleeps(
            before: { mac in
                try mac.write("x\n", "Drafts/Sub/x.md")
                try mac.write("other\n", "Drafts/Other.md")
            },
            changes: [
                { try $0.move("Drafts", to: "Old") },
                { mac in
                    try FileManager.default.createDirectory(at: mac.folder().appendingPathComponent("Drafts"), withIntermediateDirectories: false)
                    try mac.move("Old/Sub", to: "Drafts/Sub")
                }
            ],
            deliveredFirst: nil,
            expected: ["Drafts/Sub/x.md": "x\n", "Old/Other.md": "other\n"],
            folders: ["Drafts", "Drafts/Sub", "Old"]
        )
    }

    /// A folder moved into a new one at the place another folder left, deeper than it: it waits for that folder to leave,
    /// rather than going into it and along with it.
    @Test
    func aFolderMovedIntoTheNameAnotherLeftGoesThere() async throws {
        try await whileBSleeps(
            before: { mac in
                try mac.write("d\n", "Drafts/d.md")
                try mac.write("plan\n", "Projects/Plan.md")
                try mac.write("k\n", "Archive/2025/k.md")
            },
            changes: [
                { try $0.move("Drafts", to: "Archive/2025/Drafts") },
                { mac in
                    try FileManager.default.createDirectory(at: mac.folder().appendingPathComponent("Drafts"), withIntermediateDirectories: false)
                    try mac.move("Projects", to: "Drafts/Projects")
                }
            ],
            deliveredFirst: nil,
            expected: ["Archive/2025/Drafts/d.md": "d\n", "Drafts/Projects/Plan.md": "plan\n", "Archive/2025/k.md": "k\n"],
            folders: ["Archive", "Archive/2025", "Archive/2025/Drafts", "Drafts", "Drafts/Projects"]
        )
    }

    /// A new note at a renamed one's old name stands, whichever arrives first; when the new one did, it was set beside the
    /// note still there, or set that one aside, and the name it was given went out over A's.
    @Test(arguments: [false, true])
    func aRenameAndANewNoteAtTheOldNameArriveTogether(newNoteFirst: Bool) async throws {
        try await whileBSleeps(
            before: { try $0.write("old\n", "Plan.md") },
            changes: [
                { try $0.move("Plan.md", to: "Plan (old).md") },
                { try $0.write("new\n", "Plan.md") }
            ],
            deliveredFirst: newNoteFirst ? { Self.place(of: $0) == "Plan.md" } : nil,
            expected: ["Plan.md": "new\n", "Plan (old).md": "old\n"],
            folders: []
        )
    }

    /// A chain of renames, the one onto a name freed by the other arriving first: each note keeps the name it was given.
    @Test
    func aChainOfRenamesArrivingTogetherKeepsEveryName() async throws {
        try await whileBSleeps(
            before: { mac in
                try mac.write("first\n", "Draft.md")
                try mac.write("second\n", "Draft 2.md")
            },
            changes: [
                { try $0.move("Draft.md", to: "Final.md") },
                { try $0.move("Draft 2.md", to: "Draft.md") }
            ],
            deliveredFirst: { Self.place(of: $0) == "Draft.md" },
            expected: ["Final.md": "first\n", "Draft.md": "second\n"],
            folders: []
        )
    }

    /// Two Macs of their own, so each call's record IDs sort anew: both sync what `before` makes on A, then A makes each of
    /// `changes`, syncing after each, while B sleeps. B then fetches them all at once, with the records `deliveredFirst`
    /// picks arriving first, and both end with `expected` (and Welcome) and `folders`.
    private func whileBSleeps(
        before: (SyncTestMac) throws -> Void,
        changes: [(SyncTestMac) throws -> Void],
        deliveredFirst: ((SyncRecord) -> Bool)?,
        expected: [String: String],
        folders: Set<String>
    ) async throws {
        let cloud = SyncTestCloud()
        let macA = SyncTestMac(cloud: cloud, name: "Mac A")
        let macB = SyncTestMac(cloud: cloud, name: "Mac B")
        defer {
            macA.cleanUp()
            macB.cleanUp()
        }
        await macA.start()
        await macB.start()
        try before(macA)
        await macA.sync()
        await macB.sync()

        for change in changes {
            try change(macA)
            await macA.sync()
        }
        if let deliveredFirst {
            macB.transport.ordersDelivery = { $0.filter(deliveredFirst) + $0.filter { !deliveredFirst($0) } }
        }
        await macB.sync()
        await macA.sync()

        let all = expected.merging(["Welcome.md": WelcomeTemplate.markdown]) { $1 }
        #expect(macB.files() == all)
        #expect(macA.files() == all)
        #expect(macB.folders() == folders)
        #expect(macA.folders() == folders)
    }

    /// Where a folder's or file's record places it.
    private static func place(of record: SyncRecord) -> String? {
        record.type == .folder
            ? SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload)?.path
            : SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.path
    }

    /// B finds A's move of the folder together with C's edit of the note from before it, at the old path, as when A's own
    /// save of the note conflicted with C's and goes again in a later batch.
    @Test
    func aFolderMoveArrivingWithAnEditAtItsOldPathKeepsTheMove() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("v1\n", "Folder/Note.md")
        await syncBoth()
        await macC.sync()

        try macC.write("v2\n", "Folder/Note.md")
        await macC.sync()
        try macA.move("Folder", to: "Moved")
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        await macB.sync()

        #expect(macB.files() == ["Welcome.md": WelcomeTemplate.markdown, "Moved/Note.md": "v2\n"])
        #expect(macB.folders() == ["Moved"], "The old folder isn't made again")

        // C edits again before it hears of the move.
        try macC.write("v3\n", "Folder/Note.md")
        await macC.sync.reconcile(.notes)
        macC.transport.sendBatch()
        await macB.sync()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Moved/Note.md": "v3\n"]
        #expect(macB.files() == expected)
        #expect(macB.folders() == ["Moved"])
        for _ in 0..<2 {
            await macA.sync()
            await macB.sync()
            await macC.sync()
        }
        for mac in [macA, macB, macC] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Moved"], "\(mac.name)")
        }
    }

    /// As above, with B renaming the moved folder before C's next edit from before the move arrives: the edit goes into
    /// the folder where B has it now.
    @Test
    func aStaleEditArrivingAfterTheFolderWasRenamedHereGoesWhereItIsNow() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("v1\n", "Folder/Note.md")
        await syncBoth()
        await macC.sync()

        try macC.write("v2\n", "Folder/Note.md")
        await macC.sync()
        try macA.move("Folder", to: "Moved")
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        await macB.sync()
        try macB.move("Moved", to: "Later")
        await macB.sync.reconcile(.notes)
        try macC.write("v3\n", "Folder/Note.md")
        await macC.sync.reconcile(.notes)
        macC.transport.sendBatch()
        await macB.sync.syncNow()

        #expect(macB.files() == ["Welcome.md": WelcomeTemplate.markdown, "Later/Note.md": "v3\n"])
        #expect(macB.folders() == ["Later"])
        for _ in 0..<2 {
            await macA.sync()
            await macB.sync()
            await macC.sync()
        }
        for mac in [macA, macB, macC] {
            #expect(mac.files() == ["Welcome.md": WelcomeTemplate.markdown, "Later/Note.md": "v3\n"], "\(mac.name)")
            #expect(mac.folders() == ["Later"], "\(mac.name)")
        }
    }

    /// As above, but C renamed the note in place: A's own place for it wins, as a move made on both Macs does, and the
    /// old folder isn't made again on the way.
    @Test
    func aFolderMoveArrivingWithARenameInItsOldPlaceKeepsTheMove() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("v1\n", "Folder/Note.md")
        await syncBoth()
        await macC.sync()

        try macC.move("Folder/Note.md", to: "Folder/Other.md")
        await macC.sync()
        try macA.move("Folder", to: "Moved")
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        await macB.sync()

        #expect(macB.folders() == ["Moved"], "The old folder isn't made again")
        for _ in 0..<2 {
            await macA.sync()
            await macB.sync()
            await macC.sync()
        }
        for mac in [macA, macB, macC] {
            #expect(mac.files() == ["Welcome.md": WelcomeTemplate.markdown, "Moved/Note.md": "v1\n"], "\(mac.name)")
            #expect(mac.folders() == ["Moved"], "\(mac.name)")
        }
    }
}
