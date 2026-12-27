import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The account's notes password on each of its Macs (`WorkspaceSync+NotesLock.swift`), and the plain copies sync keeps of
/// a note locked with it (`WorkspaceSync+LockedCopies.swift`).
extension WorkspaceSyncTests {
    private static let first = NoteKey.unstretched(salt: 1, byte: 1)
    private static let second = NoteKey.unstretched(salt: 2, byte: 2)

    /// The keys the record in iCloud opens for `key`.
    private func keysInCloud(openedBy key: NoteKey) -> Set<NoteKeyParameters> {
        let lock = cloud.record(.notesLock).flatMap { SyncPayloads.decode(NotesLock.self, from: $0.payload) }
        return lock?.isOpened(by: key) == true ? lock?.passwords ?? [] : []
    }

    @Test
    func aPasswordAndItsChangeReachTheAccountsOtherMacs() async throws {
        await syncBoth()
        let lock = NotesLock(key: Self.first, hint: "street")
        try macA.notesLock.set(lock, replacing: macA.notesLock.lock)
        await syncBoth()
        #expect(macB.notesLock.lock == lock)

        try macB.notesLock.set(lock.changed(to: Self.second, hint: nil, openedBy: Self.first), replacing: macB.notesLock.lock)
        await macB.sync()
        await macA.sync()
        #expect(macA.notesLock.lock?.earlierKeys(openedBy: Self.second) == [Self.first])
    }

    @Test(arguments: [true, false])
    func aPasswordSyncsWithEitherToggleOn(workspaces: Bool) async throws {
        for mac in [macA, macB] {
            mac.settings.update { settings in
                settings.syncsWorkspaces = workspaces
                settings.syncsSettings = !workspaces
            }
            await mac.sync.optionsChanged()
        }
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        await syncBoth()

        #expect(macB.notesLock.lock == NotesLock(key: Self.first))
    }

    @Test
    func ofTwoPasswordsSetApartTheFirstSavedStands() async throws {
        await syncBoth()
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        try macB.notesLock.set(NotesLock(key: Self.second), replacing: macB.notesLock.lock)
        await syncBoth()
        #expect(macA.notesLock.lock?.isOpened(by: Self.first) == true)
        #expect(macB.notesLock.lock?.isOpened(by: Self.first) == true)

        _ = macB.notesLock.unlock(with: [Self.first, Self.second])
        await macB.sync()
        await macA.sync()
        #expect(macA.notesLock.lock?.earlierKeys(openedBy: Self.first) == [Self.second])
        #expect(isUpToDate(macA) && isUpToDate(macB))
    }

    /// A whole fetch brings the version it changed from again, with no other Mac having changed it.
    @Test
    func aChangeNotYetSentOutlivesAWholeFetch() async throws {
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        await syncBoth()
        // Forgotten, so it holds none of the first's keys, and only its being newer keeps it.
        try macA.notesLock.set(NotesLock(key: Self.second), replacing: macA.notesLock.lock)
        await macA.sync.optionsChanged()
        await syncBoth()

        #expect(macA.notesLock.lock?.isOpened(by: Self.second) == true)
        #expect(macB.notesLock.lock?.isOpened(by: Self.second) == true)
    }

    @Test
    func aLostPasswordFileComesBackRatherThanANewPasswordGoingOverTheAccounts() async throws {
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        await syncBoth()
        macB.sync.stop()
        try FileManager.default.removeItem(at: macB.profile.notesLockURL)
        await macB.restart(configuring: { $0.failsFetch = true })
        #expect(macB.notesLock.lock == nil)
        macB.transport.failsFetch = false
        try macB.notesLock.set(NotesLock(key: Self.second), replacing: macB.notesLock.lock)
        await macB.sync()
        await macB.sync()

        #expect(macB.notesLock.lock?.isOpened(by: Self.first) == true)
        #expect(keysInCloud(openedBy: Self.first) == [Self.first.parameters])
    }

    @Test(arguments: [true, false])
    func aMacUpdatedFromABuildBeforeLockedNotesFetchesThePasswordOnce(workspaces: Bool) async throws {
        macB.settings.update { $0.syncsWorkspaces = workspaces }
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        await syncBoth()
        let store = try #require(macB.sync.store)
        store.removeBase(.notesLock)
        store.update { $0.notesLockFetched = false }
        store.save()
        try FileManager.default.removeItem(at: macB.profile.notesLockURL)

        await macB.restart()
        await macB.sync()

        #expect(macB.notesLock.lock == NotesLock(key: Self.first))
        #expect(macB.sync.store?.state.notesLockFetched == true, "Not fetched again at the next launch")
    }

    @Test
    func aNewerMarkneatsPasswordIsNeitherTakenNorWrittenOver() async throws {
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        await syncBoth()
        cloud.restamp(.notesLock) { $0.schemaVersion = SyncBaseStore.version + 1 }
        let newer = cloud.record(.notesLock)
        await macB.sync()
        try macB.notesLock.set(NotesLock(key: Self.second), replacing: macB.notesLock.lock)
        await macB.sync()

        #expect(cloud.record(.notesLock) == newer)
        #expect(macB.sync.issues.count == 1)
    }

    @Test
    func aPasswordGoneFromICloudGoesUpAgain() async throws {
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        await syncBoth()
        _ = cloud.delete(.notesLock)
        await macA.sync.optionsChanged()
        await macA.sync()

        #expect(keysInCloud(openedBy: Self.first) == [Self.first.parameters])
    }

    @Test(arguments: [AccountChoice.merge, .startFresh])
    func anotherAccountGetsThePasswordOnlyWhenMerged(choice: AccountChoice) async throws {
        try macA.notesLock.set(NotesLock(key: Self.first), replacing: macA.notesLock.lock)
        await syncBoth()
        let other = SyncTestCloud()
        other.signIn(as: "other")
        await macA.switchAccount(to: other)
        await macA.sync.resolveAccountChange(choice)
        await macA.sync()

        #expect((other.record(.notesLock) != nil) == (choice == .merge))
        #expect(macA.notesLock.lock == (choice == .merge ? NotesLock(key: Self.first) : nil))
        try macA.notesLock.set(NotesLock(key: Self.second), replacing: macA.notesLock.lock)
        let keys = macA.notesLock.unlock(with: [Self.first, Self.second])
        #expect(keys.count == 2, "What's still under the last account's password opens")
    }

    // MARK: - Locking a note another Mac edited

    /// Whichever syncs first. The edit's version at the name would go out over the lock, on every Mac.
    @Test(arguments: [true, false])
    func aNoteLockedOnOneMacAndEditedOnAnotherStaysLocked(lockSyncsFirst: Bool) async throws {
        try macA.write("secret\n", "Note.md")
        await syncBoth()
        try MarkdownFileStore.lock(macA.folder().appendingPathComponent("Note.md"), with: Self.first)
        let locked = try #require(macA.read("Note.md"))
        try macB.write("secret, edited\n", "Note.md")
        for mac in lockSyncsFirst ? [macA, macB] : [macB, macA] {
            await mac.sync()
        }
        await syncBoth()
        await syncBoth()

        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Note.md": locked, "Note (Conflict from Mac B).md": "secret, edited\n"
        ]
        #expect(macA.files() == expected)
        #expect(macB.files() == expected)
    }

    @Test
    func anEditBesideALockedNoteIsKeptOnceHoweverOftenTried() async throws {
        try macA.write("secret\n", "Note.md")
        await syncBoth()
        try MarkdownFileStore.lock(macA.folder().appendingPathComponent("Note.md"), with: Self.first)
        await macA.sync()
        try macB.write("secret, edited\n", "Note.md")
        let path = macB.folder().appendingPathComponent("Note.md").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path) }
        await macB.sync()
        await macB.sync()

        #expect(macB.files().keys.sorted() == ["Note (Conflict from Mac B).md", "Note.md", "Welcome.md"])
    }

    /// The rename sends the locked version again.
    @Test
    func aLockRemovedHereStaysRemovedAsAnotherMacRenamesTheNote() async throws {
        let note = try macA.write("secret\n", "Note.md")
        try MarkdownFileStore.lock(note, with: Self.first)
        await syncBoth()
        try macB.write("secret\n", "Note.md")
        try macA.move("Note.md", to: "New.md")
        await syncBoth()
        await syncBoth()

        #expect(macA.files() == ["Welcome.md": WelcomeTemplate.markdown, "New.md": "secret\n"])
        #expect(macB.files() == macA.files())
    }

    // MARK: - Copies sync keeps

    private func backup(on mac: SyncTestMac) throws -> URL {
        try #require(mac.sync.backupDirectory).appendingPathComponent("Workspaces/Notes")
    }

    /// `syncs` off closes the store the note's text is found by, and `renamed` leaves it naming a file that's gone.
    @Test(arguments: [(true, false), (false, false), (false, true)])
    func lockingANoteTakesItsTextFromWhatSyncKeepsForMerging(syncs: Bool, renamed: Bool) async throws {
        try macA.write("secret\n", "Note.md")
        try macA.write("plain\n", "Other.md")
        await syncBoth()
        let store = try #require(macA.sync.store)
        let (note, other) = try (#require(cloud.fileID("Note.md")), #require(cloud.fileID("Other.md")))
        #expect(store.baseContent(note) != nil)
        if !syncs {
            macA.sync.stop()
        }
        if renamed {
            try macA.move("Note.md", to: "Renamed.md")
        }
        let url = macA.folder().appendingPathComponent(renamed ? "Renamed.md" : "Note.md")
        try MarkdownFileStore.lock(url, with: Self.first)
        await macA.sync.notesLocked([url], keys: NoteKeyring(Self.first))

        #expect(store.baseContent(note) == nil)
        #expect(store.baseContent(other) == Data("plain\n".utf8))
    }

    @Test
    func lockingANoteSealsItsBackupAndTheImagesOnlyItShows() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("secret ![](own.png) ![](both.png)\n", "Plans/Note.md")
        try macC.write("![](Plans/both.png)\n", "Other.md")
        try macC.write("own", "Plans/own.png")
        try macC.write("both", "Plans/both.png")
        await macC.start()
        let backup = try backup(on: macC)
        // The backup keeps the name the workspace had.
        try macC.registry.rename(.notes, to: "Journal")
        try macC.write("secret, edited\n", "Plans/Note.md")
        let url = macC.folder().appendingPathComponent("Plans/Note.md")
        try MarkdownFileStore.lock(url, with: Self.first)
        await macC.sync.notesLocked([url], keys: NoteKeyring(Self.first))

        let sealed = try Data(contentsOf: backup.appendingPathComponent("Plans/Note.md"))
        #expect(try LockedNoteEnvelope.open(sealed, with: Self.first) == Data("secret ![](own.png) ![](both.png)\n".utf8))
        #expect(LockedImageEnvelope.isLocked(backup.appendingPathComponent("Plans/own.png")))
        #expect(try Data(contentsOf: backup.appendingPathComponent("Plans/both.png")) == Data("both".utf8))
        #expect(try Data(contentsOf: backup.appendingPathComponent("Other.md")) == Data("![](Plans/both.png)\n".utf8))
    }

    /// Moved there while sync was off, so its text is kept under the workspace it left.
    @Test
    func aNoteLockedInAnotherWorkspaceThanItSyncedInLosesItsText() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("secret\n", "Note.md")
        await syncBoth()
        let store = try #require(macA.sync.store)
        let note = try #require(cloud.fileID("Note.md"))
        macA.sync.stop()
        let url = macA.folder(work.id).appendingPathComponent("Note.md")
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Note.md"), to: url)
        try MarkdownFileStore.lock(url, with: Self.first)
        await macA.sync.notesLocked([url], keys: NoteKeyring(Self.first))

        #expect(store.baseContent(note) == nil)
    }

    @Test
    func everyAccountsCopiesGoWithAnImageTwoLockedNotesShow() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        let notes = try ["One.md", "Two.md"].map { try macC.write("![](both.png)\n", $0) }
        try macC.write("both", "both.png")
        await macC.start()
        await macC.sync()
        let (first, firstStore) = try (backup(on: macC), #require(macC.sync.store))
        let firstID = try #require(cloud.fileID("One.md"))
        #expect(firstStore.baseContent(firstID) != nil)
        let other = SyncTestCloud()
        other.signIn(as: "other")
        await macC.switchAccount(to: other)
        await macC.sync.resolveAccountChange(.merge)
        await macC.sync()
        let (second, secondStore) = try (backup(on: macC), #require(macC.sync.store))
        let secondID = try #require(other.fileID("One.md"))
        #expect(secondStore.baseContent(secondID) != nil)
        #expect(first != second)
        for note in notes {
            try MarkdownFileStore.lock(note, with: Self.first)
        }
        await macC.sync.notesLocked(notes, keys: NoteKeyring(Self.first))

        #expect(firstStore.baseContent(firstID) == nil)
        #expect(secondStore.baseContent(secondID) == nil)
        for backup in [first, second] {
            #expect(MarkdownFileStore.isLocked(backup.appendingPathComponent("One.md")))
            #expect(LockedImageEnvelope.isLocked(backup.appendingPathComponent("both.png")))
        }
    }

    @Test
    func aPlainNotesCopiesStay() async throws {
        try macA.write("plain\n", "Note.md")
        await syncBoth()
        let note = try #require(cloud.fileID("Note.md"))
        await macA.sync.notesLocked([macA.folder().appendingPathComponent("Note.md")], keys: NoteKeyring(Self.first))

        #expect(macA.sync.store?.baseContent(note) != nil)
    }

    /// The background relocks before it sends, when the keys can't tell what the note shows any more.
    @Test
    func anImageAddedJustBeforeARelockJoinsItsNotesShare() async throws {
        let keys = NoteKeyring(Self.first)
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        let note = phone.folder().appendingPathComponent("Plan.md")
        try LockedNoteEnvelope.seal(Data("Plan\n".utf8), with: Self.first).write(to: note)
        await phone.sync()
        let root = try #require(cloud.fileID("Plan.md"))
        _ = try #require(await phone.share(root))
        await phone.sync()

        try LockedNoteEnvelope.seal(Data("![Map](map.png)\n".utf8), with: Self.first).write(to: note)
        let image = phone.folder().appendingPathComponent("map.png")
        try LockedImageEnvelope.seal(Data("map".utf8), with: Self.first).write(to: image)
        await phone.sync.notesWillLock()
        keys.removeAll()
        await phone.sync.enterBackground()
        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == root.name)
    }
}
