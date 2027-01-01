import Foundation
import LocalAuthentication
import MarkneatKit

/// Setting and changing the account's notes password.
extension NotesLockService {
    /// The salt of the password this device set, in the profile's preferences while that's the account's: each unlock goes on
    /// with the notes left under an earlier one, as those a device that hadn't heard of the change sends later. Once another
    /// device sets one, that device seals the notes, and both doing it would conflict.
    private static let resealingKey = "resealsLockedNotes"

    /// Makes `password` the account's, its first or in place of a forgotten one, whose notes it opens too only if they're
    /// unlocked now, as the device's check can without the password.
    package func setPassword(_ password: String, hint: String?) async throws {
        try await serially { [self] in
            let current = services.notesLock.lock
            let key = try await NoteKey.derive(from: password, parameters: .random())
            try services.notesLock.set(NotesLock(key: key, hint: hint), replacing: current)
            keys.add(key)
            // For the old key to join the new lock: nothing may hold it again.
            _ = services.notesLock.unlock(with: keys.all)
            keysChanged()
            noteActivity()
            await keep([key])
        }
    }

    /// Replaces a forgotten password, as `setPassword(_:hint:)` does. The new one opens the notes unlocked now, those under
    /// the keys this device kept, now or once they're next read, and those whose old password is typed here later, so the
    /// person passes the device's check first, shown with `reason`, or anyone at the device could set theirs; one with no
    /// check locks the notes instead. Throws when they don't pass, and `LockingError.earlierKeys` when the kept keys can't
    /// open the notes locked last, unless `leavingNotes`, the person having been told.
    package func resetPassword(_ password: String, hint: String?, reason: String, leavingNotes: Bool = false) async throws {
        if opensWithDevice {
            guard try await unlockWithDevice(reason: reason) == .opened || leavingNotes else {
                throw LockingError.earlierKeys
            }
        } else {
            let held = keys.all
            if try await confirmDevice(reason: reason) {
                guard await isInFront() else {
                    throw LAError(.appCancel)
                }
                // Back, if the check put a watch's app behind, which relocks it: the new password is to open the notes they did.
                await serially { [self] in await take(held) }
            } else {
                await relock()
            }
        }
        try await setPassword(password, hint: hint)
    }

    /// Replaces `password` with `new`, and seals this account's notes and images again under it. `nil` when `password` is
    /// wrong, else what was left, which the new password opens all the same.
    package func changePassword(from password: String, to new: String, hint: String?) async throws -> LockedFiles.Left? {
        let isChanged = try await serially { [self] in
            guard let current = services.notesLock.lock else {
                return false
            }
            let old = try await NoteKey.derive(from: password, parameters: current.parameters)
            guard current.isOpened(by: old) else {
                return false
            }
            let key = try await NoteKey.derive(from: new, parameters: .random())
            let changed = try current.changed(to: key, hint: hint, openedBy: old)
            let preferences = services.profile.preferences
            let earlier = preferences.data(forKey: Self.resealingKey)
            // First, so none is missed should the app end between them.
            preferences.set(key.parameters.salt, forKey: Self.resealingKey)
            do {
                try services.notesLock.set(changed, replacing: current)
            } catch {
                // Another device's change came first, and that one seals the notes again.
                preferences.set(earlier, forKey: Self.resealingKey)
                throw error
            }
            let opened = services.notesLock.unlock(with: keys.all + [key])
            opened.forEach(keys.add)
            keysChanged()
            noteActivity()
            await keep(opened)
            await services.iCloud.sync?.notesWillOpen()
            await services.sessions.checkShut()
            return true
        }
        guard isChanged else {
            return nil
        }
        return await finishResealing()
    }

    /// Seals what a changed password left under an earlier one; what it left of that.
    @discardableResult
    func finishResealing() async -> LockedFiles.Left {
        let preferences = services.profile.preferences
        guard let lock = services.notesLock.lock, let key else {
            return .init()
        }
        let earlier = lock.passwords.subtracting([key.parameters])
        let own = NoteKeyring(keys.all)
        let deleted = services.profile.recentlyDeleted.directory
        // Whichever device changed the password, as no other holds these, and first: one put back meanwhile is done.
        let leftDeleted = await FileWork.onQueue {
            guard !earlier.isEmpty, FileManager.default.fileExists(atPath: deleted.path) else {
                return LockedFiles.Left()
            }
            return LockedFiles.reseal(in: deleted, from: earlier, with: key, keys: own)
        }
        guard let salt = preferences.data(forKey: Self.resealingKey), services.notesLock.lock == lock else {
            return leftDeleted
        }
        guard salt == lock.parameters.salt else {
            preferences.set(nil, forKey: Self.resealingKey)
            return leftDeleted
        }
        let folders = workspaceFolders(includingRecents: true)
        let files = filesAlone
        var left = await FileWork.onQueue {
            LockedFiles.Left(
                [leftDeleted] + folders.map { LockedFiles.reseal(in: $0.root, from: earlier, with: key, keys: own) }
                    + files.map { LockedFiles.reseal($0.file, from: earlier, with: key, keys: own) }
            )
        }
        withExtendedLifetime((folders, files)) {}
        // As on a drive that isn't connected.
        let reached = Set(folders.map(\.workspace))
        left.folders += services.recents.folders.filter { !reached.contains(.folder($0)) }.map(\.url)
        return left
    }
}
