import Foundation
import LocalAuthentication
import MarkneatKit
import Observation

/// Opens and shuts the account's locked notes: its password, the keys unlocked now, and letting go of them.
///
/// Its operations run one at a time (`serially`), so a relock never lands inside an unlock. Work on many files takes keys of
/// its own and runs outside that order, or a relock would wait for it, the notes showing meanwhile; only
/// sync's compare of shared notes (`notesWillLock()`), which needs the keys, holds one up.
@MainActor
@Observable
package final class NotesLockService {
    package enum Unlocking: Equatable, Sendable {
        case opened
        /// Right for other notes, which are open now, but what was asked for is under another password.
        case otherPassword
        case wrong
    }

    /// How long the app may take to come back in front after the device's check.
    nonisolated static let returnLimit = Duration.seconds(2)

    /// Whether Touch ID, Face ID or the device's passcode can open the notes in place of the password.
    package private(set) var opensWithDevice = false
    /// Counts unlocks and relocks: what's drawn from a sealed file is stale after each.
    package private(set) var keyChanges = 0
    /// Told of each, for what only the apps with an editor keep (`ImageStore`).
    @ObservationIgnored package var onKeysChanged: () -> Void = {}

    @ObservationIgnored let keys: NoteKeyring
    @ObservationIgnored unowned let services: AppServices
    @ObservationIgnored let keychain: any NoteKeychain
    @ObservationIgnored private let elapsed: () -> Duration
    @ObservationIgnored private(set) var lastActivity = Duration.zero
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private(set) var last: Task<Void, Never>?
    /// What unlocking goes on to do with the notes' files, which tests wait for.
    @ObservationIgnored var catchingUp: Task<Void, Never>?

    init(services: AppServices, keys: NoteKeyring, keychain: any NoteKeychain) {
        self.services = services
        self.keys = keys
        self.keychain = keychain
        elapsed = Self.elapsed(on: services.clock)
        Task { [weak self] in await self?.refreshDevice() }
    }

    package var hasPassword: Bool {
        services.notesLock.lock != nil
    }

    package var hint: String? {
        services.notesLock.lock?.hint
    }

    /// The account's own key, while unlocked: what a note is locked, or made locked, with.
    package var key: NoteKey? {
        // The keyring isn't observed.
        _ = keyChanges
        return services.notesLock.lock.flatMap { keys.key(for: $0.parameters) }
    }

    /// Whether the account's own key is unlocked, which locking a note takes; not once another device changes the
    /// password, until the new one is typed.
    package var isUnlocked: Bool {
        key != nil
    }

    /// Whether any note is unlocked, one under another password included.
    package var holdsKeys: Bool {
        _ = keyChanges
        return !keys.isEmpty
    }

    // MARK: - Unlocking

    /// Unlocks what `password` opens: the account's notes, and `note`, which may be under another, as one shared by
    /// someone else. Throws `NoteLockError` for a note no password opens.
    package func unlock(_ password: String, for note: URL? = nil) async throws -> Unlocking {
        try await serially { [self] in
            let lock = services.notesLock.lock
            let kept = note.flatMap { services.sessions.session(for: $0)?.key }
            let own = try await parameters(of: note)
            var seen: Set<NoteKeyParameters> = []
            let tried = ([own, lock?.parameters].compactMap(\.self) + services.notesLock.superseded.map(\.parameters))
                .filter { seen.insert($0).inserted }
            var opened: [NoteKey] = []
            for parameters in tried where !opened.contains(where: { $0.parameters == parameters }) {
                let key = try await NoteKey.derive(from: password, parameters: parameters)
                // Only what proves itself: a mistyped password makes a key of the same parameters.
                opened += services.notesLock.unlock(with: [key])
                guard parameters == own, let note, !opened.contains(key) else {
                    continue
                }
                if key == kept {
                    opened.append(key)
                } else if await FileWork.onQueue({ LockedFiles.opens(note, with: key) }) {
                    opened.append(key)
                }
            }
            guard !opened.isEmpty else {
                return .wrong
            }
            // With those unlocked before: only together do two passwords' keys join (`NotesLockStore.unlock(with:)`).
            opened += services.notesLock.unlock(with: keys.all + opened).filter { !opened.contains($0) }
            await keep(opened)
            await take(opened)
            // Without a note, only the account's present password will do: an earlier one opens no key to lock with.
            let isOpen = own.map { keys.key(for: $0) != nil } ?? isUnlocked
            return isOpen ? .opened : .otherPassword
        }
    }

    /// Unlocks with the keys this device kept, once the person passes its check, shown with `reason`. `wrong` when they
    /// open nothing, and a password is still needed, as after another device changed it. Throws when they don't pass
    /// or leave the app, and `NoteLockError` for a note no key opens.
    package func unlockWithDevice(for note: URL? = nil, reason: String) async throws -> Unlocking {
        // Outside the order: the check waits on the person, and a relock mustn't.
        let kept = try await keychain.load(reason: reason)
        guard await isInFront() else {
            // Left meanwhile: opened now, the notes would stay open unseen. Not `wrong`, which a reset leaves notes over.
            throw LAError(.appCancel)
        }
        return try await serially { [self] in
            guard !services.lifecycle.isInBackground else {
                throw LAError(.appCancel)
            }
            guard !kept.isEmpty else {
                return .wrong
            }
            let own = try await parameters(of: note)
            await take(kept + services.notesLock.unlock(with: kept))
            if let own {
                return keys.key(for: own) != nil ? .opened : isUnlocked ? .otherPassword : .wrong
            }
            return isUnlocked ? .opened : .wrong
        }
    }

    /// Whether the app is in front, or is within a moment: a watch's passcode screen may put it behind until it closes.
    func isInFront() async -> Bool {
        let lifecycle = services.lifecycle
        guard lifecycle.isInBackground else {
            return true
        }
        let (clock, asked) = (services.clock, elapsed())
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await lifecycle.inForeground() }
            group.addTask { try? await clock.sleep(for: Self.returnLimit) }
            await group.next()
            group.cancelAll()
        }
        // Suspended meanwhile, both end together however long it was.
        return !lifecycle.isInBackground && elapsed() - asked < Self.returnLimit
    }

    private func parameters(of note: URL?) async throws -> NoteKeyParameters? {
        guard let note else {
            return nil
        }
        let kept = services.sessions.session(for: note)?.key
        return try await FileWork.onQueue { try LockedFiles.parameters(of: note, keeping: kept) }
    }

    func take(_ opened: [NoteKey]) async {
        opened.forEach(keys.add)
        keysChanged()
        noteActivity()
        await services.sessions.checkShut()
        catchUp()
    }

    // MARK: - Relocking

    /// Lets go of every key and what they opened, saving first. A note whose edits won't save stays open behind its gate
    /// (`DocumentSession.isGated`).
    package func relock() async {
        await serially { [self] in
            guard !keys.isEmpty else {
                return
            }
            for model in services.windows.models {
                await model.finishForRelock()
            }
            await services.sessions.flushAll()
            await sealImagesOfOpenNotes()
            await services.iCloud.sync?.notesWillLock()
            services.sessions.relock()
            timer?.cancel()
            timer = nil
            keysChanged()
        }
    }

    /// The person used the app, which puts off the relock.
    package func noteActivity() {
        lastActivity = elapsed()
        if timer == nil {
            startTimer()
        }
    }

    package func setTimeout(_ timeout: NotesTimeout) {
        services.settings.update { $0.notesTimeout = timeout }
        timer?.cancel()
        timer = nil
        startTimer()
    }

    private func startTimer() {
        guard !keys.isEmpty, let timeout = services.settings.settings.notesTimeout.duration else {
            return
        }
        let clock = services.clock
        timer = Task { [weak self] in
            while let self, case let left = lastActivity + timeout - elapsed(), left > .zero {
                guard (try? await clock.sleep(for: left)) != nil else {
                    return
                }
            }
            // Its own cancelling the timer mustn't cancel the saves it waits for.
            guard let self else {
                return
            }
            timer = nil
            Task { await self.relock() }
        }
    }

    func keysChanged() {
        keyChanges += 1
        onKeysChanged()
    }

    // MARK: - The device's check

    /// Whether this device is to keep the keys behind its own check; `opensWithDevice` says whether it has any.
    package var keepsForDevice: Bool {
        services.settings.settings.opensNotesWithDevice
    }

    package var deviceCheck: DeviceCheck {
        services.system.deviceCheck
    }

    package var timeout: NotesTimeout {
        services.settings.settings.notesTimeout
    }

    /// Whether this device keeps the keys behind its own check. Off, it forgets those it has.
    package func setOpensWithDevice(_ opens: Bool) async {
        services.settings.update { $0.opensNotesWithDevice = opens }
        if opens {
            await keep(keys.all)
        } else {
            await keychain.removeAll()
            await refreshDevice()
        }
    }

    func keep(_ opened: [NoteKey]) async {
        if services.settings.settings.opensNotesWithDevice {
            _ = await keychain.save(opened)
        }
        await refreshDevice()
    }

    private func refreshDevice() async {
        let holds = await keychain.holdsKeys()
        if opensWithDevice != holds {
            opensWithDevice = holds
        }
    }

    // MARK: - Order

    /// Runs `work` after what was asked for before it.
    func serially<Result: Sendable>(_ work: @escaping @MainActor () async throws -> Result) async rethrows -> Result {
        let previous = last
        let (done, finish) = AsyncStream.makeStream(of: Void.self)
        last = Task { for await _ in done {} }
        defer { finish.finish() }
        await previous?.value
        return try await work()
    }

    private static func elapsed<C: Clock<Duration>>(on clock: C) -> () -> Duration {
        let start = clock.now
        return { start.duration(to: clock.now) }
    }
}
