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
    @ObservationIgnored private let clock: any Clock<Duration>
    /// Rewrites of notes' links Markneat is making as what they point at moves, which open sessions merge into unsaved
    /// edits; every writer of such a rewrite expects it here first.
    public let rewrites = RewriteExpectations()

    public init(storage: any DocumentStorage = FileSystemDocumentStorage(), clock: any Clock<Duration> = ContinuousClock()) {
        self.storage = storage
        self.clock = clock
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
        let session = DocumentSession(url: url, storage: storage, clock: clock, rewrites: rewrites)
        let key = ObjectIdentifier(session)
        sessions.append(session)
        owners[key] = owner
        claims[key] = 1
        Task { await session.open() }
        return .session(session)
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
    /// save where they are, which reads the disk.
    public func flush(within item: URL) async {
        for session in sessions where session.hasUnsavedChanges && Self.isAt(session.url, orWithin: item) {
            await session.flush()
        }
    }

    /// Whether `url` is `item` or inside it, past symbolic links and `/private` alike, even while it's briefly gone.
    public static func isAt(_ url: URL, orWithin item: URL) -> Bool {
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

    /// Sessions whose edits aren't on disk after a flush: their save failed, the file was deleted, or it's in conflict.
    public var sessionsWithUnsavedChanges: [DocumentSession] {
        sessions.filter(\.hasUnsavedChanges)
    }
}
