import Foundation

/// The result of a save attempt.
enum SaveOutcome: Sendable {
    /// Nothing changed since the last save.
    case upToDate
    /// Saving isn't allowed now: the file is read-only, deleted, in conflict, changed on disk, or closed.
    case skipped
    case saved(SerializedDocument, generation: Int, mode: SaveMode, key: NoteKey?)
    case failed(String, generation: Int)
    /// The file changed, or went away, since Markneat last read or wrote it, and nothing had said so yet; writing would
    /// have overwritten that change unseen.
    case changedOnDisk(DiskCheck)
}

/// What a save is for, which decides what it may write over.
enum SaveMode: Equatable, Sendable {
    /// Unsaved edits, over the file as Markneat last read or wrote it.
    case edits
    /// The person kept their version over the one in a conflict, which has this stamp.
    case overwriting(FileStamp?)
    /// The person restored a deleted file, which must still be gone.
    case recreating

    /// An unknown stamp expects one no file has, so the save compares content before writing rather than skipping the
    /// check. `content`, the digest of the text last read or written, is checked too where the stamp's clock is coarse.
    func expectation(known: FileStamp?, content: Data?) -> WriteExpectation {
        switch self {
        case .edits:
            .stamp(known ?? .unmatched, content: content)
        case .overwriting(let stamp):
            .stamp(stamp ?? .unmatched, content: content)
        case .recreating:
            .missing
        }
    }
}

/// What a look at the file on disk found.
enum DiskCheck: Sendable {
    /// The content is what the session last read or wrote; only whether it's writable or locked may have changed.
    case unchanged(ReadOnlyReason?, key: NoteKey?)
    case changed(DiskVersion)
    /// No file at the URL checked, which the session compares with where its file is now: a rename the presenter
    /// hadn't reported yet makes a check of the old path find nothing.
    case missing(checked: URL)
    case unreadable(any Error)
    /// The note is locked, and its key isn't unlocked.
    case locked
}

/// The file's content as another app left it.
struct DiskVersion: Sendable {
    let file: LoadedMarkdownFile
    let digest: Data
    /// The text's digest the agent knew on disk before this, which the session's document was built from: a rewrite
    /// merges into unsaved edits only over that (`DocumentSession.mergeRewrite`). `digest` itself when the text didn't
    /// change, but the session had no document yet to show it.
    var replacing: Data?
}

/// One result of the agent's, numbered in the order the agent produced it.
struct AgentFinding: Sendable {
    enum Result: Sendable {
        case saved(SaveOutcome)
        case checked(DiskCheck)
    }

    let sequence: Int
    let result: Result
}

/// Does a session's file I/O, one operation at a time, so a save and a check of the disk never interleave. Every
/// operation is synchronous inside the actor, so none suspends halfway.
///
/// Each save and check publishes its result as a `SessionEvent.found` from inside the operation, so the session applies
/// results in exactly the order they happened; results returned through separate awaits could arrive in either order,
/// and an older finding about the disk would land on top of a newer one.
///
/// It runs on a serial queue of its own: coordinated reads and writes block while another app holds the file or
/// iCloud downloads it, and blocking Swift's shared pool would stall unrelated work, the presenter's saves included.
actor DocumentFileAgent {
    private let queue = DispatchSerialQueue(label: "com.afollestad.markneat.document-file")
    private let storage: any DocumentStorage
    private let state: SessionState
    private let events: AsyncStream<SessionEvent>.Continuation
    /// The digest of the content on disk as of the last read or write, which tells another app's change from an echo of
    /// Markneat's own save.
    private var knownDigest: Data?
    /// The file's stamp as of the last read or write, which each save expects to find inside its coordinated write.
    private var knownStamp: FileStamp?
    private var sequence = 0
    static let lockedMessage = "The note was locked since you opened it. Unlock it to save your changes."

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(storage: any DocumentStorage, state: SessionState, events: AsyncStream<SessionEvent>.Continuation) {
        self.storage = storage
        self.state = state
        self.events = events
    }

    func load(presenter: DocumentFilePresenter) throws -> LoadedMarkdownFile {
        let url = state.snapshot.url
        let file: LoadedMarkdownFile
        do {
            file = try storage.read(url, presenter: presenter)
        } catch MarkdownFileError.locked {
            // A later look tells a replaced file by it (`noticeReplacement(_:)`).
            knownStamp = storage.stamp(of: url)
            throw MarkdownFileError.locked
        }
        knownDigest = Self.digest(file.source.bytes)
        knownStamp = file.stamp
        state.update { $0.key = file.form.key }
        return file
    }

    /// Saves for `mode` and publishes the outcome. Returns the finding's sequence, for the session to wait on, and the
    /// outcome itself, for a caller off the main actor (the presenter) that can't wait on the session.
    @discardableResult
    func save(_ mode: SaveMode, presenter: DocumentFilePresenter) -> (sequence: Int, outcome: SaveOutcome) {
        let outcome = write(mode, presenter: presenter)
        return (publish(.saved(outcome)), outcome)
    }

    /// Looks at the disk and publishes what it found. Returns the finding's sequence.
    @discardableResult
    func checkDisk(presenter: DocumentFilePresenter) -> Int {
        // From here on, a new request needs a check of its own (`DocumentSession.requestDiskCheck()`).
        state.update { $0.checkQueued = false }
        return publish(.checked(inspect(presenter: presenter)))
    }

    private func publish(_ result: AgentFinding.Result) -> Int {
        sequence += 1
        events.yield(.found(AgentFinding(sequence: sequence, result: result)))
        return sequence
    }

    /// Writes the latest document, only over what `mode` expects to find on disk. The expectation is checked inside the
    /// coordinated write (`DocumentStorage.write(_:as:to:presenter:expecting:)`): a check before it would miss a
    /// writer or deleter that holds the file while the document serializes.
    ///
    /// When the expectation fails, a look at the disk decides: another app's change or a deletion comes back as
    /// `.changedOnDisk`; content that only looks different (a `touch`, a rename mid-save) is learned and the write retried
    /// at the file's current URL.
    private func write(_ mode: SaveMode, presenter: DocumentFilePresenter) -> SaveOutcome {
        let snapshot = state.snapshot
        guard snapshot.canSave(mode), let document = snapshot.document else {
            return .skipped
        }
        guard mode != .edits || snapshot.generation != snapshot.savedGeneration else {
            return .upToDate
        }
        let serialized = MarkdownSerializer.serialize(document)
        var expectation = mode.expectation(known: knownStamp, content: knownDigest)
        for _ in 0..<3 {
            let current = state.snapshot
            guard current.canSave(mode) else {
                return .skipped
            }
            do {
                knownStamp = try storage.write(
                    serialized.bytes,
                    as: MarkdownFileForm(encoding: snapshot.encoding, key: current.key),
                    to: current.url,
                    presenter: presenter,
                    expecting: expectation
                )
            } catch MarkdownFileError.changedOnDisk {
                let check = inspect(presenter: presenter)
                switch check {
                case .missing(let checked) where hasMoved(from: checked):
                    // Renamed under the write; the next attempt writes at the new URL.
                    continue
                case .changed, .missing:
                    return .changedOnDisk(check)
                case .unreadable:
                    // Something other than the last version is there, and nothing says what; it isn't overwritten unseen.
                    return .failed("The file changed on disk and couldn't be read.", generation: snapshot.generation)
                case .locked:
                    return .failed(Self.lockedMessage, generation: snapshot.generation)
                case .unchanged:
                    expectation = SaveMode.edits.expectation(known: knownStamp, content: knownDigest)
                    continue
                }
            } catch {
                return .failed(error.localizedDescription, generation: snapshot.generation)
            }
            knownDigest = Self.digest(serialized.bytes)
            let isUnfollowed = mode == .recreating || current.url.isThroughLink
            state.update { values in
                values.savedGeneration = max(values.savedGeneration, snapshot.generation)
                values.mustPresentAgain = values.mustPresentAgain || isUnfollowed
            }
            return .saved(serialized, generation: snapshot.generation, mode: mode, key: current.key)
        }
        return .failed("The file keeps changing on disk.", generation: snapshot.generation)
    }

    /// Whether the presenter followed the file from `url`. Never by waiting for its queue, which holds another app's request
    /// to save (`savePresentedItemChanges`) until the save here is done.
    private func hasMoved(from url: URL) -> Bool {
        state.following.withLock { _ in }
        return state.snapshot.url != url
    }

    /// Reads the file and compares it with what Markneat last read or wrote.
    ///
    /// A change becomes the known content, so it isn't reported twice, and stops saves until the session has reloaded
    /// it or holds it as a conflict (`SessionState.Values.unreviewedDigest`); otherwise a save queued before the
    /// session applies this finding would overwrite the change unseen.
    private func inspect(presenter: DocumentFilePresenter) -> DiskCheck {
        let url = state.snapshot.url
        guard let stamp = storage.stamp(of: url) else {
            return .missing(checked: url)
        }
        let file: LoadedMarkdownFile
        do {
            file = try storage.read(url, presenter: presenter)
        } catch MarkdownFileError.locked {
            // The known stamp stays, so no save takes the locked file for the one it read.
            noticeReplacement(stamp)
            // An earlier look may have ended after the relock and brought it back.
            state.update { values in
                if values.document == nil {
                    values.key = nil
                }
            }
            return .locked
        } catch {
            return .unreadable(error)
        }
        let digest = Self.digest(file.source.bytes)
        noticeReplacement(file.stamp)
        knownStamp = file.stamp
        state.update { $0.key = file.form.key }
        // A session that shows nothing yet, its note locked until now, takes the text even when it's what it last knew.
        guard digest != knownDigest || state.snapshot.document == nil else {
            return .unchanged(file.readOnlyReason, key: file.form.key)
        }
        let replacing = knownDigest
        knownDigest = digest
        // Text already known is no change a save could overwrite; marked after the session took it, it would stop saves.
        if digest != replacing {
            state.update { $0.unreviewedDigest = digest }
        }
        return .changed(DiskVersion(file: file, digest: digest, replacing: replacing))
    }

    /// Markneat's own replacing saves are coordinated, and the system follows them; another file number is a file that
    /// came back, or another writer's replacement.
    private func noticeReplacement(_ stamp: FileStamp?) {
        if let number = stamp?.fileNumber, let known = knownStamp?.fileNumber, number != known {
            state.update { $0.mustPresentAgain = true }
        }
    }

    private static func digest(_ bytes: [UInt8]) -> Data {
        MarkdownFileStore.digest(ofText: bytes)
    }
}
