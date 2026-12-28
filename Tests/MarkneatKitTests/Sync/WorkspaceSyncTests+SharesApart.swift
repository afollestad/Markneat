import Foundation
import Testing

@testable import MarkneatKit

/// Two notes, each shared with someone else.
extension WorkspaceSyncTests {
    /// `renamed`: with a file already in their share, rather than a new one.
    @Test(arguments: [false, true])
    func aFileOfOneShareTakesNoNameInAnother(renamed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("# Diary\n", "Diary.md")
        await syncBoth()
        let plan = try await shareFromMacA("Plan.md")
        let id = SyncRecordID.make(.file, in: plan.zone)
        if renamed {
            someoneSaves(id, at: "Notes.md", in: plan)
            await settle()
            #expect(macA.read("Notes.md") == "theirs\n")
        }
        let diary = try await shareFromMacA("Diary.md")

        someoneSaves(id, at: "Diary.md", in: plan)
        await settle()

        for mac in [macA, macB] {
            #expect(mac.read("Diary.md") == "# Diary\n")
            #expect(mac.read("Diary 2.md") == "theirs\n")
        }
        #expect(cloud.fileID("Diary.md") == diary)
    }

    enum Slept: CaseIterable, Sendable {
        case sharing, renaming, both
    }

    /// A device that slept through how a shared note came by its name, or is new, tells it from the version of the person it's
    /// shared with, who saved it after someone else took the name in another share.
    @Test(arguments: Slept.allCases, [false, true])
    func aDeviceThatSleptLeavesASharedNoteItsName(slept: Slept, diaryFirst: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("# Diary\n", slept == .renaming ? "Journal.md" : "Diary.md")
        await syncBoth()
        let plan = try await shareFromMacA("Plan.md")
        await settle()
        let diary = try await shareFromMacA(slept == .renaming ? "Journal.md" : "Diary.md")
        if slept == .renaming {
            await settle()
            try macA.move("Journal.md", to: "Diary.md")
            await macA.sync()
            await macA.sync()
        }
        let mac = slept == .both ? SyncTestMac(cloud: cloud, name: "Mac C") : macB

        cloud.tick(60)
        try someoneSaves(plan, at: "Diary.md")
        cloud.tick(60)
        try someoneSaves(diary, at: "Diary.md")
        mac.transport.ordersDelivery = { records in
            records.sorted { first, second in first.id != second.id && first.id == (diaryFirst ? diary : plan) }
        }
        if slept == .both {
            await mac.start()
        }
        await mac.sync()
        await settle()
        await mac.sync()

        #expect(cloud.fileID("Diary.md") == diary)
        for mac in [macA, macB, mac] {
            #expect(mac.read("Diary.md") == "# Diary\nmore\n")
            #expect(mac.read("Diary 2.md") == "# Plan\nmore\n")
        }
    }

    /// By a device that slept through its leaving.
    @Test(arguments: [false, true])
    func aFileBackAtANameItLeftTakesItFromNoNoteThereSince(diaryFirst: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("# Diary\n", "Journal.md")
        await syncBoth()
        let plan = try await shareFromMacA("Plan.md")
        let diary = try await shareFromMacA("Journal.md")
        try someoneSaves(plan, at: "Diary.md")
        await settle()

        cloud.tick(60)
        try someoneSaves(plan, at: "Other.md")
        await macA.sync()
        cloud.tick(60)
        try macA.move("Journal.md", to: "Diary.md")
        await macA.sync()
        await macA.sync()
        cloud.tick(60)
        try someoneSaves(plan, at: "Diary.md")
        macB.transport.ordersDelivery = { records in
            records.sorted { first, second in first.id != second.id && first.id == (diaryFirst ? diary : plan) }
        }
        await macB.sync()
        await settle()

        #expect(cloud.fileID("Diary.md") == diary)
        for mac in [macA, macB] {
            #expect(mac.read("Diary.md") == "# Diary\n")
            #expect(mac.read("Diary 2.md") == "# Plan\nmore\nmore\nmore\n")
        }
    }

    @Test
    func aFileTakenOutOfItsShareByItsOwnerTakesNoSharedNotesName() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("# Diary\n", "Diary.md")
        await syncBoth()
        let plan = try await shareFromMacA("Plan.md")
        let id = SyncRecordID.make(.file, in: plan.zone)
        someoneSaves(id, at: "Notes.md", in: plan)
        await settle()
        let diary = try await shareFromMacA("Diary.md")

        try someoneSaves(id, at: "Diary.md", parent: nil)
        await settle()

        #expect(macA.read("Diary.md") == "# Diary\n")
        #expect(macB.read("Diary.md") == "# Diary\n")
        #expect(cloud.fileID("Diary.md") == diary)
    }

    /// Adds a line as an app of someone else's does, which keeps when the file took its path unless it's a new one.
    private func someoneSaves(_ id: SyncRecordID, at path: String) throws {
        try someoneSaves(id, at: path, parent: cloud.record(id)?.parent)
    }

    private func someoneSaves(_ id: SyncRecordID, at path: String, parent: String?) throws {
        let was = try #require(cloud.record(id))
        let old = try #require(SyncPayloads.decode(SyncPayloads.File.self, from: was.payload))
        let text = try #require(was.content?.data()) + Data("more\n".utf8)
        let file = SyncPayloads.File(
            path: path, digest: SyncDigest.of(text), size: text.count, basedOn: old.digest,
            placedAt: path == old.path ? old.placedAt ?? was.trustedEditedAt : nil
        )
        cloud.restamp(id) { record in
            record.payload = SyncPayloads.encode(file)
            record.content = .inline(text)
            record.editedAt = cloud.now()
            record.modifiedBy = .account("someone")
            record.parent = parent
        }
    }

    /// Claiming to have been there first.
    private func someoneSaves(_ id: SyncRecordID, at path: String, in root: SyncRecordID) {
        let content = Data("theirs\n".utf8)
        let file = SyncPayloads.File(path: path, digest: SyncDigest.of(content), size: content.count, placedAt: .distantPast)
        cloud.plant(SyncRecord(
            id: id, type: .file, payload: SyncPayloads.encode(file), content: .inline(content), parent: root.name, modifiedBy: .account("someone")
        ))
    }
}
