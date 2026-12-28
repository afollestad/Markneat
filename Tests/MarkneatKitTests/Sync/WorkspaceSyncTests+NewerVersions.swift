import Foundation
import Testing

@testable import MarkneatKit

/// Files changed by a newer Markneat, on another of the account's devices or by someone a note is shared with.
extension WorkspaceSyncTests {
    func newerSaves(_ text: String, as id: SyncRecordID, by editor: SyncEditor = .account("someone")) {
        cloud.restamp(id) { record in
            var file = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)
            file?.digest = SyncDigest.of(Data(text.utf8))
            record.payload = file.map(SyncPayloads.encode) ?? record.payload
            record.content = .inline(Data(text.utf8))
            record.schemaVersion = SyncBaseStore.version + 1
            record.modifiedBy = editor
            record.editedAt = cloud.now()
        }
    }

    private func newerAdds(_ text: String, at path: String, to root: SyncRecordID, unknown: Bool = false) -> SyncRecordID {
        let id = SyncRecordID.make(.file, in: root.zone)
        let file = SyncPayloads.File(path: path, digest: SyncDigest.of(Data(text.utf8)), size: text.utf8.count)
        var record = SyncRecord(
            id: id, type: .file, payload: SyncPayloads.encode(file), content: .inline(Data(text.utf8)),
            schemaVersion: unknown ? .max : SyncBaseStore.version + 1, parent: root.name, modifiedBy: .account("someone")
        )
        record.isUnknownType = unknown
        cloud.plant(record)
        return id
    }

    /// As the app does, updated to a version that reads `id`.
    func update(_ mac: SyncTestMac, toRead id: SyncRecordID) async {
        cloud.restamp(id) { $0.schemaVersion = SyncBaseStore.version }
        mac.sync.store?.update { $0.deferredAt = SyncBaseStore.version - 1 }
        mac.sync.flush()
        await mac.restart()
    }

    @Test(arguments: [SyncEditor.account("someone"), .thisAccount], [false, true])
    func aNoteANewerMarkneatChangedWaitsAlone(editor: SyncEditor, relaunched: Bool) async throws {
        try macA.write("one\n\ntwo\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        newerSaves("one\n\ntwo, theirs\n", as: root, by: editor)
        await settle()
        if relaunched {
            macA.sync.flush()
            await macA.restart()
        }
        try macA.write("one, mine\n\ntwo\n", "Plan.md")
        try macA.write("mine\n", "Mine.md")
        await settle()

        #expect(macB.read("Mine.md") == "mine\n")
        #expect(cloud.record(root)?.content?.data() == Data("one\n\ntwo, theirs\n".utf8), "Nothing goes out over it")
        #expect(macB.sync.issues.contains { $0.contains("“Plan.md” was changed by a newer Markneat") })

        await update(macA, toRead: root)
        await update(macB, toRead: root)
        await settle()
        #expect(macA.read("Plan.md") == "one, mine\n\ntwo, theirs\n")
        #expect(macB.read("Plan.md") == "one, mine\n\ntwo, theirs\n")
    }

    /// Its save meets the newer version, too large for the server to send back with it.
    @Test
    func anEditSentAsANewerMarkneatChangesTheNoteGoesNotOverIt() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        let root = try #require(cloud.fileID("Plan.md"))
        try macA.write("mine\n", "Plan.md")
        macA.transport.beforeSending = {
            self.newerSaves("theirs\n", as: root)
            self.cloud.restamp(root) { $0.content = nil }
        }
        await macA.sync()
        macA.transport.beforeSending = nil
        await settle()

        #expect(cloud.record(root)?.schemaVersion == SyncBaseStore.version + 1)
        #expect(macA.read("Plan.md") == "mine\n")
    }

    @Test(arguments: [false, true])
    func anItemOfATypeOnlyANewerMarkneatKnowsHoldsTheWorkspaceBackAsItsOwners(isOwn: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        var unknown = SyncRecord(
            id: SyncRecordID(zone: root.zone, name: "tag-1"), type: .file, payload: Data("{}".utf8), schemaVersion: .max, parent: root.name,
            modifiedBy: isOwn ? .thisAccount : .account("someone")
        )
        unknown.isUnknownType = true
        cloud.plant(unknown)
        await settle()
        try macA.write("mine\n", "Mine.md")
        await settle()

        #expect(macB.read("Mine.md") == (isOwn ? nil : "mine\n"))
    }

    /// `unknown`: an item of a type only a newer one knows, which CloudKit won't delete the note under either.
    @Test(arguments: [false, true])
    func aNoteTrashedTakesWhatANewerMarkneatAdded(unknown: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let picture = newerAdds("map", at: "map.png", to: root, unknown: unknown)
        await settle()
        #expect(macA.read("map.png") == nil)

        _ = try await trash("Plan.md", on: macA)
        await settle()

        #expect(cloud.record(root) == nil)
        #expect(cloud.record(picture) == nil)
        #expect(macB.read("Plan.md") == nil)
    }

    /// It stays while the note does: the trash is undone before anything goes out.
    @Test
    func aTrashUndoneKeepsAPictureANewerMarkneatAdded() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let picture = newerAdds("map", at: "map.png", to: root)
        await settle()

        macA.transport.failsSends = true
        let note = macA.folder().appendingPathComponent("Plan.md")
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("Plan")
        let answer = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try FileManager.default.moveItem(at: note, to: trashed)
        await macA.sync.trashed(answering: answer)
        await macA.sync()
        macA.sync.keepAskingToStopSharing(answer)
        try FileManager.default.moveItem(at: trashed, to: note)
        await macA.sync()
        macA.transport.failsSends = false
        await settle()

        #expect(cloud.record(root) != nil)
        #expect(cloud.record(picture) != nil)
    }

    /// First heard of in the fetch before the note's deletion would go.
    @Test
    func aNoteTrashedAsANewerMarkneatAddsAPictureGoesWithIt() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        await macA.sync.syncLocalChanges()
        let answer = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        await macA.sync.trashed(answering: answer)
        cloud.tick(5)
        _ = newerAdds("map", at: "map.png", to: root)
        await macA.sync.syncNow()
        await macA.sync.syncLocalChanges()
        await macA.sync.syncLocalChanges()

        #expect(cloud.record(root) == nil)
    }

    /// `moved`: to another workspace, which takes this Mac's older text there.
    @Test(arguments: [false, true])
    func aDeletionGoesNotOutOverANewerVersion(moved: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("v1\n", "Plan.md")
        await settle()
        let id = try #require(cloud.fileID("Plan.md"))
        newerSaves("v2\n", as: id, by: .thisAccount)
        await macA.sync()
        cloud.tick(5)
        let note = macA.folder().appendingPathComponent("Plan.md")
        if moved {
            try FileManager.default.moveItem(at: note, to: #require(macA.registry.directory(for: work.id)).appendingPathComponent("Plan.md"))
        } else {
            try FileManager.default.removeItem(at: note)
        }
        await settle()

        #expect(cloud.record(id)?.content?.data() == Data("v2\n".utf8))
        await update(macA, toRead: id)
        await settle()
        #expect(macA.read("Plan.md") == "v2\n")
    }

    /// Someone else's version, once this Mac forgot what it had agreed.
    @Test
    func aNoteThatWaitsForAnUpdateIsntSentAgainOnceThisMacMerges() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        newerSaves("v2\n", as: root)
        await settle()
        macA.sync.forgetToMerge(.notes, refetching: true)
        await macA.sync()
        await macA.sync()
        await settle()

        // The note and the Welcome.
        #expect(cloud.records.values.filter { $0.type == .file }.count == 2)
    }

    @Test
    func aNewMacKeepsItsWelcomeWhileTheAccountsWaitsForAnUpdate() async throws {
        await syncBoth()
        newerSaves("mine now\n", as: .notesWelcome, by: .thisAccount)
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        await macC.start()
        await macC.sync()

        #expect(macC.read(WelcomeTemplate.fileName) != nil)
    }

    /// This Mac has a file of its own there, never synced, which would otherwise arrive beside it once updated.
    @Test
    func aFileWhereANewerMarkneatPutOneWaitsUntilThatGoes() async throws {
        await syncBoth()
        let id = cloud.plantPicture("file-newer", at: "Plan.md", holding: "theirs\n")
        cloud.restamp(id) { $0.schemaVersion = SyncBaseStore.version + 1 }
        await macA.sync()
        try macA.write("mine\n", "Plan.md")
        await macA.sync()
        await macA.sync()
        #expect(cloud.records.values.filter { WorkspaceSync.path(of: $0) == "Plan.md" }.count == 1)

        _ = cloud.delete(id)
        await settle()
        #expect(macB.read("Plan.md") == "mine\n")
    }

    @Test
    func aNoteANewerMarkneatChangedIsntSharedUntilUpdated() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        newerSaves("v2\n", as: try #require(cloud.fileID("Plan.md")), by: .thisAccount)
        await macA.sync()

        await #expect(throws: CloudKitShareError.newerVersion) {
            _ = try await macA.sync.shareNote(at: "Plan.md", in: .notes, unsavedNotes: [], rewrites: macA.rewrites) { note in
                try shareLikeTheService(note)
            }
        }
    }

    /// Its share ended, its picture still names it as `parent`, which another note shows too.
    @Test(arguments: [false, true])
    func aNoteNoLongerSharedTakesNoNewerPictureWithIt(moved: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        let (root, picture) = try await shareWithAPicture(from: macA)
        cloud.stopSharing(try #require(cloud.record(root)?.shareName))
        try macA.write("![](map.png)\n", "Other.md")
        await settle()
        newerSaves("map, marked up", as: picture, by: .thisAccount)
        await settle()
        cloud.tick(5)

        let note = macA.folder().appendingPathComponent("Plan.md")
        if moved {
            try FileManager.default.moveItem(at: note, to: #require(macA.registry.directory(for: work.id)).appendingPathComponent("Plan.md"))
        } else {
            try FileManager.default.removeItem(at: note)
        }
        await settle()
        #expect(cloud.record(picture)?.content?.data() == Data("map, marked up".utf8))

        await update(macA, toRead: picture)
        await update(macB, toRead: picture)
        await settle()
        #expect(macA.read("map.png") == "map, marked up")
        #expect(cloud.record(root) == nil, "It waited for the picture only")
    }

    enum Unheld: CaseIterable {
        case newMac, broughtBack
    }

    /// This Mac has nothing of the note but that a newer Markneat changed it.
    @Test(arguments: Unheld.allCases)
    func aPictureOfANoteThatWaitsStaysInItsShare(_ unheld: Unheld) async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        newerSaves("![](map.png) theirs\n", as: root)
        let mac = unheld == .newMac ? SyncTestMac(cloud: cloud, name: "Mac C") : macA
        if unheld == .newMac {
            await mac.start()
        } else {
            await settle()
            try FileManager.default.removeItem(at: mac.folder().appendingPathComponent("Plan.md"))
            await mac.sync()
            await mac.sync.answer(try #require(mac.sync.stopSharingQuestions.first), stopSharing: false)
        }
        await mac.sync()
        try mac.write("map, marked up", "map.png")
        try mac.write("![](map.png)\n", "Other.md")
        await mac.sync()
        await mac.sync()
        #expect(cloud.record(picture)?.content?.data() == Data("map, marked up".utf8))
        #expect(cloud.record(picture)?.parent == root.name)

        _ = try await share("Other.md", from: mac)
        #expect(cloud.record(picture)?.parent == root.name)
    }

    @Test
    func aWaitingNotesPinReachesOtherMacs() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        newerSaves("v2\n", as: try #require(cloud.fileID("Plan.md")), by: .thisAccount)
        await settle()
        setPinned(true, "Plan.md", on: macA)
        await settle()

        #expect(macB.host.pins[.notes] == ["Plan.md"])
    }

    @Test
    func aWaitingNoteStaysPinnedAsThisMacMergesAgain() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        setPinned(true, "Plan.md", on: macA)
        await syncBoth()
        newerSaves("v2\n", as: try #require(cloud.fileID("Plan.md")), by: .thisAccount)
        await settle()
        macA.sync.forgetToMerge(.notes, refetching: true)
        await settle()

        #expect(macB.host.pins[.notes] == ["Plan.md"])
    }
}
