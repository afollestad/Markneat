import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

/// The account's notes password as its devices share it (`NotesLock`) and one device keeps it (`NotesLockStore`).
@MainActor
@Suite
struct NotesLockTests {
    private let first = NoteKey.unstretched(salt: 1, byte: 1)
    private let second = NoteKey.unstretched(salt: 2, byte: 2)
    private let third = NoteKey.unstretched(salt: 3, byte: 3)
    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    private func store(_ name: String = "lock") -> NotesLockStore {
        NotesLockStore(fileURL: folder.url.appendingPathComponent("\(name).json"))
    }

    private func isSame(_ keys: [NoteKey], as expected: [NoteKey]) -> Bool {
        keys.count == expected.count && expected.allSatisfy(keys.contains)
    }

    @Test
    func onlyThePasswordsOwnKeyOpensIt() throws {
        let lock = NotesLock(key: first, hint: "street")
        let mistyped = NoteKey.unstretched(salt: 1, byte: 9)

        #expect(lock.isOpened(by: first))
        #expect(!lock.isOpened(by: mistyped))
        #expect(!lock.isOpened(by: second))
        #expect(throws: NoteLockError.cannotOpen) { try lock.changed(to: second, hint: nil, openedBy: mistyped) }
    }

    @Test
    func aChangedPasswordOpensTheKeysOfEveryEarlierOne() throws {
        let lock = try NotesLock(key: first)
            .changed(to: second, hint: nil, openedBy: first)
            .changed(to: third, hint: "new", openedBy: second)

        #expect(isSame(lock.earlierKeys(openedBy: third), as: [first, second]))
        #expect(lock.earlierKeys(openedBy: second).isEmpty)
        #expect(lock.hint == "new")
    }

    @Test
    func whatDevicesShareHoldsNoKey() throws {
        let lock = try NotesLock(key: first).changed(to: second, hint: nil, openedBy: first)
        let payload = String(bytes: SyncPayloads.encode(lock), encoding: .utf8) ?? ""

        for key in [first, second] {
            let raw = key.key.withUnsafeBytes { Data($0) }
            #expect(!payload.contains(raw.base64EncodedString()))
        }
    }

    @Test
    func aCountOutOfBoundsIsRefused() throws {
        let payload = try #require(String(bytes: SyncPayloads.encode(NotesLock(key: first)), encoding: .utf8))
        #expect(SyncPayloads.decode(NotesLock.self, from: Data(payload.utf8)) == NotesLock(key: first))

        let huge = payload.replacingOccurrences(of: "600000", with: "4000000000")
        #expect(SyncPayloads.decode(NotesLock.self, from: Data(huge.utf8)) == nil)
    }

    @Test
    func aPasswordOutlivesARelaunch() throws {
        try store().set(NotesLock(key: first, hint: "street"), replacing: nil)

        #expect(store().lock == NotesLock(key: first, hint: "street"))
    }

    @Test
    func aPasswordThatCannotBeSavedIsNotSet() throws {
        let blocked = NotesLockStore(fileURL: try folder.write("", to: "file").appendingPathComponent("lock.json"))

        #expect(throws: (any Error).self) { try blocked.set(NotesLock(key: first), replacing: nil) }
        #expect(blocked.lock == nil)
    }

    @Test
    func theFirstOfTwoPasswordsSetApartStandsAndTakesTheOthersKeyOnceBothAreKnown() throws {
        let store = store()
        try store.set(NotesLock(key: second), replacing: nil)
        try store.take(NotesLock(key: first))
        #expect(store.lock?.isOpened(by: first) == true)

        #expect(isSame(store.unlock(with: [first]), as: [first]))
        #expect(store.superseded.count == 1)

        let relaunched = self.store()
        #expect(isSame(relaunched.unlock(with: [second, first]), as: [first, second]))
        #expect(relaunched.superseded.isEmpty)
        #expect(relaunched.lock.map { isSame($0.earlierKeys(openedBy: first), as: [second]) } == true)
    }

    @Test
    func aChangeStandsOverAnEarlierKeyAddedToThePasswordItChanged() throws {
        let store = store()
        let original = NotesLock(key: first)
        try store.set(original, replacing: nil)
        try store.set(original.changed(to: second, hint: nil, openedBy: first), replacing: original)
        try store.take(original.adding([third], openedBy: first))

        #expect(store.lock?.isOpened(by: second) == true)
        #expect(isSame(store.unlock(with: [second]), as: [first, second, third]))
        #expect(store.lock.map { isSame($0.earlierKeys(openedBy: second), as: [first, third]) } == true)
    }

    /// Each standing over the other, two devices would send theirs back and forth for good.
    @Test
    func ofTwoPasswordsThatHoldEachOthersKeysTheAccountsStands() throws {
        let store = store()
        try store.set(NotesLock(key: second).adding([first], openedBy: second), replacing: nil)
        let account = try NotesLock(key: first).adding([second], openedBy: first)
        try store.take(account)

        #expect(store.lock == account)
        #expect(store.superseded.isEmpty)
    }

    @Test
    func keysAddedApartUnderOnePasswordJoinWithoutIt() throws {
        let lock = NotesLock(key: first)
        let (one, other) = (store("one"), store("other"))
        try one.set(lock.adding([second], openedBy: first), replacing: nil)
        try other.set(lock.adding([third], openedBy: first), replacing: nil)
        try one.take(#require(other.lock))
        try other.take(#require(one.lock))

        #expect(one.lock == other.lock)
        #expect(one.lock.map { isSame($0.earlierKeys(openedBy: first), as: [second, third]) } == true)
    }

    @Test
    func aForgottenPasswordsKeysComeBackShouldItBeRemembered() throws {
        let store = store()
        try store.set(NotesLock(key: first).changed(to: second, hint: nil, openedBy: first), replacing: nil)
        try store.set(NotesLock(key: third), replacing: store.lock)
        #expect(store.lock?.passwords == [third.parameters])

        #expect(isSame(store.unlock(with: [third, second]), as: [first, second, third]))
        #expect(store.lock?.passwords.count == 3)
    }

    @Test
    func aKeyNoLockProvesIsNeitherGivenBackNorAdded() throws {
        let store = store()
        try store.set(NotesLock(key: first).changed(to: second, hint: nil, openedBy: first), replacing: nil)
        try store.set(NotesLock(key: third), replacing: store.lock)
        let mistyped = NoteKey.unstretched(salt: 3, byte: 9)
        let mistypedEarlier = NoteKey.unstretched(salt: 1, byte: 9)
        let shared = NoteKey.unstretched(salt: 4, byte: 4)
        #expect(store.unlock(with: [mistyped, mistypedEarlier, shared]).isEmpty)

        #expect(isSame(store.unlock(with: [mistypedEarlier, shared, third, second]), as: [first, second, third]))
        #expect(store.lock?.passwords == [first.parameters, second.parameters, third.parameters])
    }

    /// Node made this. Never replace it: it stands for the password an account has set.
    @Test
    func aPasswordSetBeforeStillOpens() throws {
        let payload = Data(#"""
        {"earlierKeys":[{"parameters":{"iterations":600000,"salt":"AgICAgICAgICAgICAgICAg=="},\#
        "sealed":"AQEBAQEBAQEBAQEBsHu4mGv1B/Hopw2frD5Mqx82bAZT/Vlgjw+OfKrwpy7T/Q/XfMBNm3e/6//pbYTm"}],\#
        "hint":"street","parameters":{"iterations":600000,"salt":"AQEBAQEBAQEBAQEBAQEBAQ=="},\#
        "verifier":"ipr4JX8F98x9y7C9q6SMLsEYn0jzhlH3f/BMoWJjQmA="}
        """#.utf8)
        let lock = try #require(SyncPayloads.decode(NotesLock.self, from: payload))

        #expect(lock.hint == "street")
        #expect(isSame(lock.earlierKeys(openedBy: first), as: [second]))
        #expect(SyncPayloads.encode(lock) == payload)
    }

    /// Typing and stretching a password takes seconds, in which sync may bring one.
    @Test
    func aPasswordNeverGoesOverOneThatArrivedMeanwhile() throws {
        let store = store()
        try store.take(NotesLock(key: first))

        #expect(throws: NoteLockError.passwordChanged) { try store.set(NotesLock(key: second), replacing: nil) }
        #expect(store.lock == NotesLock(key: first))
    }
}
