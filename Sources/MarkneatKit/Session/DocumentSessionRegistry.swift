import Foundation
import Observation

/// A window that shows documents; each file is open in at most one at a time.
public struct SessionOwner: Hashable, Sendable {
    public let id: UUID

    public init(id: UUID = UUID()) {
        self.id = id
    }
}

/// The open `DocumentSession`s, one per file, each claimed by the window showing it. A second window that selects the
/// same file learns which window has it rather than opening a second session, whose saves would race the first's.
@MainActor
@Observable
public final class DocumentSessionRegistry {
    public enum Claim {
        case session(DocumentSession)
        /// Another window shows this file.
        case openElsewhere(SessionOwner)
    }

    public private(set) var sessions: [DocumentSession] = []
    @ObservationIgnored private var owners: [ObjectIdentifier: SessionOwner] = [:]
    /// Bumped by every claim, so a release that waited on a save can tell its session was claimed again meanwhile.
    @ObservationIgnored private var claims: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private let storage: any DocumentStorage
    @ObservationIgnored private let versions: any ConflictVersionSource
    @ObservationIgnored private let clock: any Clock<Duration>
    /// Rewrites of notes' links Markneat is making as what they point at moves, which open sessions merge into unsaved
    /// edits; every writer of such a rewrite expects it here first.
    public let rewrites: RewriteExpectations
    /// What opens locked notes, and the images sealed with them.
    public var keys: NoteKeyring? {
        rewrites.keys
    }
    @ObservationIgnored private let trashDirectory: URL?
    /// Cleared by `suspendPresenting()` until `resumePresenting()`: a session claimed meanwhile presents nothing.
    @ObservationIgnored private var presentsFiles = true
    /// Run on each new session before it opens, so a test can stand in for its parsing (a large file's start shown first).
    @ObservationIgnored var preparingSession: (DocumentSession) -> Void = { _ in }

    /// `keys` opens the locked notes `rewrites` are made in, as `storage`'s does those opened; `trashDirectory` is where notes
    /// deleted wait.
    public init(
        storage: any DocumentStorage = FileSystemDocumentStorage(),
        versions: any ConflictVersionSource = SystemConflictVersions(),
        clock: any Clock<Duration> = ContinuousClock(),
        keys: NoteKeyring? = nil,
        trashDirectory: URL? = nil
    ) {
        rewrites = RewriteExpectations(keys: keys)
        self.storage = storage
        self.versions = versions
        self.clock = clock
        self.trashDirectory = trashDirectory
    }

    /// The session for `url`, opening one when there's none, unless another owner has it.
    public func claim(_ url: URL, by owner: SessionOwner) -> Claim {
        if let existing = session(for: url) {
            let key = ObjectIdentifier(existing)
            if let current = owners[key], current != owner {
                return .openElsewhere(current)
            }
            owners[key] = owner
            claims[key, default: 0] += 1
            return .session(existing)
        }
        let session = DocumentSession(url: url, storage: storage, versions: versions, clock: clock, rewrites: rewrites)
        let key = ObjectIdentifier(session)
        sessions.append(session)
        owners[key] = owner
        claims[key] = 1
        if !presentsFiles {
            session.suspendPresenting()
        }
        preparingSession(session)
        Task { await session.open() }
        return .session(session)
    }

    public func suspendPresenting() {
        presentsFiles = false
        sessions.forEach { $0.suspendPresenting() }
    }

    public func resumePresenting() {
        presentsFiles = true
        sessions.forEach { $0.resumePresenting(trashDirectory: trashDirectory) }
    }

    public func itemMoved(from source: URL, to destination: URL) {
        sessions.forEach { $0.itemMoved(from: source, to: destination) }
    }

    public func session(for url: URL) -> DocumentSession? {
        let path = url.canonicalFilePath
        return sessions.first { $0.url.canonicalFilePath == path }
    }

    public func owner(of session: DocumentSession) -> SessionOwner? {
        owners[ObjectIdentifier(session)]
    }

    /// Saves and closes `owner`'s session. Returns `false`, keeping it open and claimed, while it holds edits that
    /// couldn't be saved and `discardingChanges` is off, so the caller can ask what to do with them.
    @discardableResult
    public func release(_ session: DocumentSession, by owner: SessionOwner, discardingChanges: Bool = false) async -> Bool {
        let key = ObjectIdentifier(session)
        guard owners[key] == owner, let claim = claims[key] else {
            return true
        }
        if !discardingChanges {
            await session.flush()
            guard !session.hasUnsavedChanges else {
                return false
            }
        }
        // Claimed again while saving, as when someone switched away and straight back.
        guard claims[key] == claim, owners[key] == owner else {
            return true
        }
        sessions.removeAll { $0 === session }
        owners[key] = nil
        claims[key] = nil
        return await session.close(discardingChanges: true)
    }

    /// Hands `owner`'s session to `newOwner`, as when a window closes over edits that couldn't be saved and the app keeps
    /// them until they save or are discarded.
    public func transfer(_ session: DocumentSession, from owner: SessionOwner, to newOwner: SessionOwner) {
        let key = ObjectIdentifier(session)
        guard owners[key] == owner else {
            return
        }
        owners[key] = newOwner
        claims[key, default: 0] += 1
    }

    /// Saves the sessions of the files at `item`, a file or a folder, or inside it; asks only those with something to
    /// save where they are, which reads the disk, and does that off the main actor: a volume gone quiet holds a read.
    public func flush(within item: URL) async {
        let unsaved = sessions.filter(\.hasUnsavedChanges)
        let urls = unsaved.map(\.url)
        let inside = await Self.whichAreAt(urls, orWithin: [item])
        for (session, isInside) in zip(unsaved, inside) where isInside {
            await session.flush()
        }
    }

    /// Whether each of `urls` is at or inside any of `items` (`isAt`), worked out on a dispatch queue, as the reads may
    /// wait on a slow volume, holding a thread a task would take from Swift's few.
    public nonisolated static func whichAreAt(_ urls: [URL], orWithin items: [URL]) async -> [Bool] {
        guard !urls.isEmpty else {
            return []
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: urls.map { url in items.contains { isAt(url, orWithin: $0) } })
            }
        }
    }

    /// Whether `url` is `item` or inside it, past symbolic links and `/private` alike, even while it's briefly gone.
    public nonisolated static func isAt(_ url: URL, orWithin item: URL) -> Bool {
        let path = LinkFollower.canonical(url)
        let base = LinkFollower.canonical(item)
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// Saves every session's pending edits, as quitting does.
    public func flushAll() async {
        for session in sessions {
            await session.flush()
        }
    }

    /// Hides what the keys opened, ahead of a `relock()` that has to wait, as for a long move; it still saves.
    public func gate() {
        keys?.beginClosing()
        sessions.forEach { $0.gate() }
    }

    /// Lets go of every key, and of what they opened. Flush first: a locked note with unsaved edits stays open, gated
    /// (`DocumentSession.isGated`), until they save.
    public func relock() {
        keys?.removeAll()
        rewrites.forgetLocked()
        sessions.forEach { $0.relock() }
    }

    /// Opens the locked notes whose keys were unlocked, and saves the edits a lock made elsewhere held up.
    public func checkShut() async {
        for session in sessions where session.isShut || session.saveFailure == DocumentFileAgent.lockedMessage {
            session.openGate()
            await session.checkDisk()
        }
    }

    /// Sessions whose edits aren't on disk after a flush: their save failed, the file was deleted, or it's in conflict.
    public var sessionsWithUnsavedChanges: [DocumentSession] {
        sessions.filter(\.hasUnsavedChanges)
    }
}
