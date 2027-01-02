import Foundation
import Synchronization

/// What a session's file presenter and file agent read without waiting for the main actor, which may itself be
/// blocked in a coordinated file operation that is waiting on them.
final class SessionState: Sendable {
    struct Values {
        var url: URL
        /// The latest document, `nil` until loaded and while the note is locked.
        var document: MarkdownDocument?
        var encoding = TextEncoding.utf8(byteOrderMark: false)
        /// What the file is locked with as of the last read, which saves seal it with; `nil` for a plain note, and once
        /// the session lets go of a locked one's document.
        var key: NoteKey?
        /// Counts edits; `savedGeneration` is the one whose bytes are on disk.
        var generation = 0
        var savedGeneration = 0
        var isReadOnly = false
        var isDeleted = false
        /// The deletion came from a file presenter notice, not a disk check that found no file. A move reported after
        /// it is the deleter moving the file aside, not a rename to follow.
        var deletionAnnounced = false
        /// A disk check was requested and the agent hasn't started it yet; it will read the disk after anything that
        /// happened so far, so another request now would only repeat it.
        var checkQueued = false
        /// The file changed on disk while there were unsaved edits; saving would overwrite that change unseen.
        var hasConflict = false
        /// The digest of a change on disk the agent found that the session hasn't reloaded or held as a conflict yet.
        var unreviewedDigest: Data?
        /// The system would miss a rename until the session registers the presenter again. It follows a presented file by
        /// its identity, and the one at the URL is another: written back after a deletion, or another writer's replacement
        /// that skipped coordination. By way of a link it also loses track for a second once a save replaces the file, and
        /// after it tells of a move by the real path, never tells of the link's own.
        var mustPresentAgain = false
        var isClosed = false

        /// Neither closed nor locked; one locked over unsaved edits counts until they save.
        var showsNote: Bool {
            document != nil && !isClosed
        }

        /// Whether a save for `mode` may write now. Recreating a deleted file is the one save a deletion allows; the
        /// session stays deleted until it succeeds.
        func canSave(_ mode: SaveMode) -> Bool {
            document != nil && !isReadOnly && !hasConflict && unreviewedDigest == nil && !isClosed && (!isDeleted || mode == .recreating)
        }

        /// Marks the change with `digest` reviewed, leaving a newer one the agent found since in place.
        mutating func clearUnreviewed(_ digest: Data) {
            if unreviewedDigest == digest {
                unreviewedDigest = nil
            }
        }
    }

    private let values: Mutex<Values>
    /// Held while the presenter works out where a move led, which reads the disk; a save that found no file waits for it.
    let following = Mutex(())

    init(url: URL) {
        values = Mutex(Values(url: url))
    }

    var snapshot: Values {
        values.withLock { $0 }
    }

    @discardableResult
    func update<Result>(_ change: (inout Values) -> Result) -> Result {
        values.withLock { change(&$0) }
    }
}

/// What reaches a session through its one ordered stream: the presenter's notices, in the order its callbacks ran, and
/// the agent's findings, in the order the agent produced them.
enum SessionEvent: Sendable {
    /// Renamed or moved; the presented URL already follows it.
    case moved(URL)
    case changed
    case gainedVersion
    case deleted
    case found(AgentFinding)
}

/// A session's `NSFilePresenter`: it follows the file across renames and moves, hears about changes and deletions,
/// and saves pending edits before another process reads the file.
///
/// Callbacks run on the presenter's own queue and never wait for the main actor: a coordinated move or delete started on
/// the main actor (as `InternalWorkspaceRegistry` renames are) blocks it until every presenter has responded. State they must change
/// right away (the URL, whether saving is allowed) goes into `SessionState`; everything else reaches the session in
/// order through `events`.
final class DocumentFilePresenter: NSObject, NSFilePresenter, Sendable {
    let state: SessionState
    let agent: DocumentFileAgent
    let events: AsyncStream<SessionEvent>.Continuation
    let presentedItemOperationQueue: OperationQueue

    init(state: SessionState, agent: DocumentFileAgent, events: AsyncStream<SessionEvent>.Continuation) {
        self.state = state
        self.agent = agent
        self.events = events
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "com.afollestad.markneat.document-presenter"
        presentedItemOperationQueue = queue
    }

    var presentedItemURL: URL? {
        state.snapshot.url
    }

    /// Follows a rename or move, except one into the Trash (how Finder deletes), one that puts the file by as an earlier
    /// version, or one after a deletion notice (a deleter moving the file aside): those stop saving at once and keep the
    /// URL where the file was, which is where `recreate()` writes it back.
    func presentedItemDidMove(to newURL: URL) {
        state.following.withLock { _ in follow(to: newURL) }
    }

    private func follow(to newURL: URL) {
        // Read before the values' lock, as these look at the disk.
        let home = state.snapshot.url
        let place = WorkspacePaths.place(newURL, reachedFrom: home)
        let isPutBy = place.isInTrash || place.isEarlierVersion(of: home)
        let followed = state.update { values in
            if isPutBy || values.deletionAnnounced {
                values.isDeleted = true
                values.deletionAnnounced = true
                return false
            }
            values.url = place
            values.mustPresentAgain = values.mustPresentAgain || place.path != newURL.path
            return true
        }
        events.yield(followed ? .moved(place) : .deleted)
    }

    func presentedItemDidChange() {
        // A replacing save announces itself as a deletion, then as this change: the file is still here, so a move after
        // it is a rename to follow.
        state.update { $0.deletionAnnounced = false }
        events.yield(.changed)
    }

    func presentedItemDidGain(_ version: NSFileVersion) {
        // The Mac also tells of versions it keeps of local saves.
        if version.isConflict {
            events.yield(.gainedVersion)
        }
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        state.update { values in
            values.isDeleted = true
            values.deletionAnnounced = true
        }
        events.yield(.deleted)
        completionHandler(nil)
    }

    /// Saves pending edits before another app reads; the agent publishes the outcome to the session itself.
    func savePresentedItemChanges(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        Task { [agent] in
            let (_, outcome) = await agent.save(.edits, presenter: self)
            if case .failed(let message, _) = outcome {
                completionHandler(CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: message]))
            } else {
                completionHandler(nil)
            }
        }
    }
}
