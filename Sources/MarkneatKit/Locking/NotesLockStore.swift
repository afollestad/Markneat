import Foundation
import Observation

/// The account's notes password on this device (`NotesLock`), kept whether or not iCloud is on.
@MainActor
@Observable
public final class NotesLockStore {
    /// `nil` until a password is set, here or on another of the account's devices.
    public private(set) var lock: NotesLock?
    /// Locks with keys the account's lacks, as a password set offline while another device set one: kept until
    /// `unlock(with:)` has both passwords' keys, since notes may still be under theirs.
    package private(set) var superseded: [NotesLock]
    @ObservationIgnored private let file: StateFile<NotesLockFile>
    /// Told of each change made here, for sync to send (`WorkspaceSync`); never of one `take(_:)` brings.
    @ObservationIgnored var onLocalChange: (() -> Void)?

    public init(fileURL: URL) {
        file = StateFile(url: fileURL)
        let stored = file.load()
        lock = stored?.lock
        superseded = stored?.superseded ?? []
    }

    /// Whether the password kept here is yet to be read: `lock` being `nil` then says nothing.
    var isUnread: Bool {
        file.isUnread
    }

    /// Takes the password once a file unread at launch reads.
    public func readAgain() {
        file.readAgain { stored in
            lock = stored?.lock
            superseded = stored?.superseded ?? []
        }
    }

    /// Makes `lock` the account's password in place of `current`, the one it was made from. Throws
    /// `NoteLockError.passwordChanged` when another device's arrived since, as while the person typed: over it, notes
    /// already under that one would need a password this one doesn't know.
    public func set(_ lock: NotesLock, replacing current: NotesLock?) throws {
        readAgain()
        guard self.lock == current else {
            throw NoteLockError.passwordChanged
        }
        try store(lock, superseding: self.lock)
        onLocalChange?()
    }

    /// Takes the account's lock from another device. The first of two set apart stands, but one this device changed from
    /// `remote`'s password goes on standing, as notes here are under it already. Two that hold each other's keys, as
    /// switching accounts can leave them, say nothing of which came last, so there too the account's stands.
    func take(_ remote: NotesLock) throws {
        readAgain()
        guard let lock else {
            try store(remote)
            return
        }
        if lock.parameters == remote.parameters {
            try store(lock.joined(with: remote))
        } else if lock.passwords.contains(remote.parameters), !remote.passwords.contains(lock.parameters) {
            try store(lock, superseding: remote)
        } else {
            try store(remote, superseding: lock)
        }
    }

    /// Leaves the account without a lock, as a new account starting fresh here must not get the last one's. It's kept, as
    /// folders outside iCloud may hold notes under it.
    func setAside() throws {
        readAgain()
        try store(nil, superseding: lock)
    }

    /// Every key that `keys` open here: those of `lock` and of the superseded locks, theirs included. What none of the locks
    /// proves, as a mistyped password's or a shared note's, is left out. Once `lock`'s own is among them, the superseded
    /// locks' keys join it for the account's other devices.
    public func unlock(with keys: [NoteKey]) -> [NoteKey] {
        readAgain()
        let locks = superseded + (lock.map { [$0] } ?? [])
        var opened: [NoteKeyParameters: NoteKey] = [:]
        var pending = keys.filter { key in locks.contains { $0.isOpened(by: key) } }
        while let key = pending.popLast() {
            guard opened[key.parameters] == nil else {
                continue
            }
            opened[key.parameters] = key
            pending += locks.flatMap { $0.earlierKeys(openedBy: key) }
        }
        if let lock, let current = opened[lock.parameters] {
            // Best effort: whatever isn't saved now is still superseded at the next unlock.
            try? reclaim(opened, into: lock, openedBy: current)
        }
        return Array(opened.values)
    }

    private func reclaim(_ opened: [NoteKeyParameters: NoteKey], into lock: NotesLock, openedBy current: NoteKey) throws {
        let reclaimed = superseded.filter { opened[$0.parameters] != nil }
        guard !reclaimed.isEmpty else {
            return
        }
        let owned = reclaimed.reduce(into: Set<NoteKeyParameters>()) { $0.formUnion($1.passwords) }
        try store(lock.adding(owned.compactMap { opened[$0] }, openedBy: current))
        onLocalChange?()
    }

    /// Keeps `lock`, and `earlier` with the superseded unless `lock` holds its every key.
    private func store(_ lock: NotesLock?, superseding earlier: NotesLock? = nil) throws {
        var kept = superseded
        if let earlier, !kept.contains(earlier) {
            kept.append(earlier)
        }
        kept.removeAll { $0.passwords.isSubset(of: lock?.passwords ?? []) }
        guard lock != self.lock || kept != superseded else {
            return
        }
        try file.save(NotesLockFile(lock: lock, superseded: kept))
        self.lock = lock
        superseded = kept
    }
}

private struct NotesLockFile: Codable {
    var lock: NotesLock?
    var superseded: [NotesLock]
}
