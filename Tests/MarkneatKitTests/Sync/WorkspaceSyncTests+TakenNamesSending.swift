import Foundation
import Testing

@testable import MarkneatKit

/// A private file at a shared note's place as a change of that note goes out or comes in, before a compare looks.
extension WorkspaceSyncTests {
    @Test(arguments: [false, true], [false, true])
    func anEditLeftToSendDoesntTakeTheNoteGivenItsName(isTrashed: Bool, fetches: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        (macA.transport.failsFetch, macA.transport.failsSends) = (true, true)
        try macA.write("# Plan\nmore\n", "Plan.md")
        await macA.sync()
        if isTrashed {
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        } else {
            try macA.move("Plan.md", to: "Party.md")
        }
        try macA.move("Draft.md", to: "Plan.md")
        (macA.transport.failsFetch, macA.transport.failsSends) = (false, false)
        if fetches {
            await macA.sync.syncNow()
        } else {
            macA.transport.sendBatch()
        }
        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        await settle()

        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        #expect(macA.read("Plan.md") == "private\n")
        #expect(isTrashed || cloud.record(root)?.content?.data() == Data("# Plan\nmore\n".utf8))
    }

    /// A copy was created when its original was.
    @Test
    func someonesEditOfATrashedSharedNoteDoesntTakeInACopyGivenItsName() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let (plan, copy) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Plan copy.md"))
        try FileManager.default.copyItem(at: plan, to: copy)
        try macA.write("# Plan\nprivate\n", "Plan copy.md")
        await settle()

        try participantWrites("theirs\n# Plan\n", "Plan.md")
        try FileManager.default.removeItem(at: plan)
        try FileManager.default.moveItem(at: copy, to: plan)
        await macA.sync.syncNow()
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("theirs\n# Plan\n".utf8))
        #expect(macA.files().values.contains("# Plan\nprivate\n"))
    }

    /// With sync off, a copy of the note edited, and the note itself saved by an app that writes a new file.
    @Test
    func anEditedCopyIsntTakenForANoteAnotherAppReplaced() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        macA.sync.stop()
        let plan = macA.folder().appendingPathComponent("Plan.md")
        try FileManager.default.copyItem(at: plan, to: macA.folder().appendingPathComponent("Mine.md"))
        try macA.write("# Plan\nprivate\n", "Mine.md")
        try FileManager.default.removeItem(at: plan)
        try Data("# Plan\nedit\n".utf8).write(to: plan)
        await macA.restart()
        await settle()

        #expect(cloud.record(root)?.content?.data() != Data("# Plan\nprivate\n".utf8))
        #expect(macA.read("Mine.md") == "# Plan\nprivate\n")
        #expect(macA.read("Plan.md") == "# Plan\nedit\n")
    }

    /// Edited, then given the name of its original, gone since: a save keeps when the copy was created.
    @Test(arguments: [false, true])
    func anEditedCopyGivenATrashedSharedOnesNameStaysOutOfItsShare(closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let (plan, copy) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Plan copy.md"))
        try FileManager.default.copyItem(at: plan, to: copy)
        await settle()
        if closed {
            macA.sync.stop()
        }
        try CoordinatedFiles.write(Data("private\n".utf8), to: copy)
        try FileManager.default.removeItem(at: plan)
        try FileManager.default.moveItem(at: copy, to: plan)
        if closed {
            await macA.restart()
        }
        await settle()

        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        #expect(macA.files().values.contains("private\n"))
    }

    /// The same, as an edit goes out or comes in before a compare.
    @Test(arguments: [false, true])
    func anEditedCopyGivenATrashedSharedOnesNameDoesntJoinTheShare(fetches: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let (plan, copy) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Plan copy.md"))
        try FileManager.default.copyItem(at: plan, to: copy)
        await settle()
        if fetches {
            try participantWrites("theirs\n# Plan\n", "Plan.md")
        } else {
            (macA.transport.failsFetch, macA.transport.failsSends) = (true, true)
            try macA.write("# Plan\nmore\n", "Plan.md")
            await macA.sync()
        }
        try CoordinatedFiles.write(Data("private\n".utf8), to: copy)
        try FileManager.default.removeItem(at: plan)
        try FileManager.default.moveItem(at: copy, to: plan)
        if fetches {
            await macA.sync.syncNow()
        } else {
            (macA.transport.failsFetch, macA.transport.failsSends) = (false, false)
            macA.transport.sendBatch()
        }
        #expect(contents(of: root)?.contains("private") != true)
        await settle()

        #expect(contents(of: root)?.contains("private") != true)
        #expect(macA.files().values.contains("private\n"))
    }

    /// An old copy moved to the Trash as the note itself is saved: nothing took its name.
    @Test
    func anEditGoesOutThoughACopyIsTrashedMeanwhile() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let (plan, copy) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Plan copy.md"))
        try FileManager.default.copyItem(at: plan, to: copy)
        await settle()
        try CoordinatedFiles.write(Data("# Plan\nmore\n".utf8), to: plan)
        try FileManager.default.moveItem(at: copy, to: macA.profile.applicationSupportDirectory.appendingPathComponent("Trashed.md"))
        await settle()

        #expect(contents(of: root) == "# Plan\nmore\n")
        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == ["Plan.md": "# Plan\nmore\n"])
    }

    private func contents(of id: SyncRecordID) -> String? {
        cloud.record(id)?.content?.data().flatMap { String(bytes: $0, encoding: .utf8) }
    }

    /// The shared note renamed, and a copy no compare has seen given its name, as an edit goes out or comes in.
    @Test(arguments: [false, true])
    func aFreshCopyGivenTheNameDoesntJoinTheShare(fetches: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let (plan, copy) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Mine.md"))
        if fetches {
            try participantWrites("theirs\n# Plan\n", "Plan.md")
        } else {
            (macA.transport.failsFetch, macA.transport.failsSends) = (true, true)
            try macA.write("# Plan\nmore\n", "Plan.md")
            await macA.sync()
        }
        try FileManager.default.copyItem(at: plan, to: copy)
        try macA.move("Plan.md", to: "Party.md")
        try macA.move("Mine.md", to: "Plan.md")
        try macA.write("private\n", "Plan.md")
        if fetches {
            await macA.sync.syncNow()
        } else {
            (macA.transport.failsFetch, macA.transport.failsSends) = (false, false)
            macA.transport.sendBatch()
        }
        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data((fetches ? "theirs\n# Plan\n" : "# Plan\nmore\n").utf8))
        #expect(macA.read("Plan.md") == "private\n")
        #expect(macA.read("Party.md") != nil)
    }
}
