import Foundation
import Observation

/// Why a document couldn't be opened.
public enum DocumentLoadFailure: Error, Equatable, Sendable {
    /// The file holds binary data, not text.
    case binary
    case unreadable(String)
}

/// One open Markdown file: its document, autosave, and what happens when the file changes underneath it.
///
/// - Edits go through `edit(_:)`, and autosave writes them once typing pauses (`AutosavePolicy`); `flush()` saves now,
///   for a file switch, a window close, or quit.
/// - The session follows its file across renames and moves, including a rename of a folder above it.
/// - A change on disk reloads the document when there are no unsaved edits, and otherwise holds the change as a
///   conflict until `keepMine()` or `useTheirs()`; nothing saves meanwhile, so neither version is lost unseen.
/// - A deleted file stops saving until `recreate()` writes it back; a failed save keeps its edits for `save()` to retry.
///
/// Every presenter notice and every result of the file agent's arrives through one ordered stream, which one loop
/// applies in turn (`handle(_:)`); calls such as `save()` wait until their own result has been applied. The loop never
/// waits for a result itself: it would arrive on the same stream, behind the event being applied.
///
/// Open it with `open()` and end it with `close()`, which flushes and stops presenting the file.
@MainActor
@Observable
public final class DocumentSession {
    public enum Phase: Equatable, Sendable {
        case loading
        case ready
        case failed(DocumentLoadFailure)
        case closed
    }

    /// Where the file is now; it changes when the file moves.
    public internal(set) var url: URL
    public private(set) var phase = Phase.loading
    public private(set) var document: MarkdownDocument?
    /// While a large file loads, its start (`MarkdownParser.preview(of:)`), to show until `document` arrives: never
    /// edited or saved, since its blocks stop short of the file. `nil` once loading ends, and for a file small enough to
    /// parse whole straight away.
    public private(set) var preview: MarkdownDocument?
    public internal(set) var readOnlyReason: ReadOnlyReason?
    /// The document isn't what's on disk: edits await a save or an editor's commit, or a conflict awaits a choice. The
    /// title bar marks it, and `close()` refuses while it's set.
    public var hasUnsavedChanges: Bool {
        hasUnsavedEdits || hasUncommittedEdits
    }
    /// Keystrokes an editor holds before committing them through `edit(_:)` (source mode does, to parse off the main
    /// actor; the rendered view does while an input method composes). While set, a change on disk becomes a conflict
    /// instead of a reload that would discard them, and `close()` refuses; the editor commits them before a flush, a
    /// file switch, or quit. An autosave waits for them too (a save that read back differently would replace the
    /// blocks they're on), and so does the file's turn to read-only, which would refuse them; each goes ahead once they
    /// land, or are taken back.
    ///
    /// Clear it only from outside an editor's own call (an input method's, which AppKit is still in): what waited is
    /// taken up at once, and a read-back taken up replaces the blocks the editor shows (`onDocumentReplaced`).
    public var hasUncommittedEdits = false {
        didSet {
            guard !hasUncommittedEdits else {
                return
            }
            takeUpHeld()
            if isAutosaveWaiting {
                isAutosaveWaiting = false
                // A timer came due meanwhile, the deadline perhaps: the save is due now.
                Task { await performSave(.edits) }
            }
        }
    }
    /// Called as the document is replaced by one no editor made (a reload, Use Theirs, a save read back as other blocks),
    /// once the session has taken it, and never from inside an editor's own call: an editor showing the old blocks
    /// takes the new ones then, before another keystroke can arrive, which it would otherwise make against blocks the
    /// session no longer has (`contentGeneration`), to be refused.
    @ObservationIgnored public var onDocumentReplaced: (@MainActor () -> Void)?
    /// A save's document, read back differently than written, that waits for uncommitted edits to land before it
    /// replaces the blocks they're on, with the generation it was written at.
    @ObservationIgnored private var heldReparse: (document: MarkdownDocument, generation: Int)?
    /// Why the file stopped being writable, found while edits were uncommitted: editing goes on until they land
    /// (`turnReadOnly(_:)`).
    @ObservationIgnored var heldReadOnlyReason: ReadOnlyReason?
    /// An autosave came due while edits were uncommitted, and waits for them.
    private(set) var isAutosaveWaiting = false
    /// Edits in the document that aren't on disk yet, or a conflict that awaits a choice.
    var hasUnsavedEdits = false
    /// Why the last save failed, until a save succeeds.
    public internal(set) var saveFailure: String?
    /// The file changed on disk while there were unsaved edits.
    public var hasConflict: Bool { incoming != nil }
    /// The version on disk while in conflict. Set it only through `setIncoming(_:)`, which also stops saving.
    private(set) var incoming: DiskVersion?
    /// The file was deleted, or moved to the Trash, while open.
    public internal(set) var isDeleted = false
    /// Counts reloads from disk. Each replaces the document wholesale, so the editor drops its undo history then.
    public internal(set) var reloadCount = 0

    /// Not reading `document`, which a ready session always has, so views that ask aren't redrawn at each edit.
    public var isEditable: Bool {
        phase == .ready && readOnlyReason == nil
    }

    @ObservationIgnored let state: SessionState
    @ObservationIgnored let agent: DocumentFileAgent
    @ObservationIgnored let presenter: DocumentFilePresenter
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let events: AsyncStream<SessionEvent>
    @ObservationIgnored private let continuation: AsyncStream<SessionEvent>.Continuation
    @ObservationIgnored private var generation = 0

    /// Counts changes to `document`'s content: loads, reloads, and edits, but not a save's re-basing on what it wrote,
    /// which changes nothing shown. Read it beside `document`, whose changes it follows.
    public var contentGeneration: Int { generation }
    /// The `contentGeneration` a save last made by reading back what it wrote, which the file reads as other blocks than
    /// the document's (`SerializedDocument.isReparsed`). It holds the text of the one before it, read as the file reads
    /// it, so an editor's undo steps, each a whole earlier document, still apply to it; a reload, or source mode's edit,
    /// brings other text.
    @ObservationIgnored public private(set) var rereadGeneration: Int?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored var autosaveTask: Task<Void, Never>?
    @ObservationIgnored var deadlineTask: Task<Void, Never>?
    /// The sequence of the last agent finding applied, and calls waiting for theirs.
    @ObservationIgnored private var appliedSequence = 0
    @ObservationIgnored private var waiters: [(sequence: Int, continuation: CheckedContinuation<Void, Never>)] = []
    /// The latest requested disk check, which later requests join while the agent hasn't started it.
    @ObservationIgnored var queuedCheck: Task<Int, Never>?
    /// Parses a large file's start and then the rest (`MarkdownParser`); tests replace them to hold loading at the start.
    @ObservationIgnored var parsePreview: @Sendable (SourceBuffer) async -> ParsePreview? = { await MarkdownParser.previewInBackground(of: $0) }
    /// `nil` once its task is cancelled, as closing cancels a load.
    @ObservationIgnored var parseRest: @Sendable (SourceBuffer, ParsePreview) async -> MarkdownDocument? = {
        await MarkdownParser.parseInBackground($0, continuing: $1)
    }

    /// Rewrites of the file's links Markneat expects to make, which merge into unsaved edits (`RewriteExpectations`).
    @ObservationIgnored let rewrites: RewriteExpectations?

    public init(
        url: URL,
        storage: any DocumentStorage = FileSystemDocumentStorage(),
        clock: any Clock<Duration> = ContinuousClock(),
        rewrites: RewriteExpectations? = nil
    ) {
        self.url = url
        self.clock = clock
        self.rewrites = rewrites
        state = SessionState(url: url)
        let (events, continuation) = AsyncStream.makeStream(of: SessionEvent.self)
        self.events = events
        self.continuation = continuation
        agent = DocumentFileAgent(storage: storage, state: state, events: continuation)
        presenter = DocumentFilePresenter(state: state, agent: agent, events: continuation)
    }

    deinit {
        if !state.snapshot.isClosed {
            NSFileCoordinator.removeFilePresenter(presenter)
            continuation.finish()
        }
    }

    /// Starts presenting the file and loads it. Calling it again waits for the first call.
    public func open() async {
        if let openTask {
            return await openTask.value
        }
        let task = Task { await load() }
        openTask = task
        await task.value
    }

    /// Applies an edit and schedules an autosave. Ignored unless the document is editable.
    ///
    /// An edit the file holds nothing of (`changesFile` false: the empty paragraph an editor makes at the document's end
    /// for the caret, which `MarkdownSerializer` leaves out) leaves nothing unsaved that wasn't: the file needn't be
    /// written for it, nor marked edited. While anything is unsaved, uncommitted edits too (whose wait holds a save's
    /// read-back for this generation, which the edit's would drop), it goes with the rest; so does one leaving a document
    /// over other bytes than the file's (undoing the paragraph puts back the document from before it, and from before
    /// any save since, whose bytes source mode would show and an edit there write). `changesFile` is read once the change
    /// has run, which can find it changed the file after all (an editor taking back blanks a save left out).
    public func edit(_ change: (inout MarkdownDocument) -> Void, changesFile: @autoclosure () -> Bool = true) {
        guard isEditable, var document else {
            return
        }
        // By the buffer's identity, which a change keeps unless it puts back another document: comparing bytes would read
        // a whole file's worth where an undo puts back one from before a save of the same bytes.
        let source = document.source.bytes.withUnsafeBufferPointer(\.baseAddress)
        change(&document)
        guard changesFile() || hasUnsavedChanges || document.source.bytes.withUnsafeBufferPointer(\.baseAddress) != source else {
            setDocument(document, saved: true)
            return
        }
        setDocument(document)
        hasUnsavedEdits = true
        scheduleAutosave()
    }

    /// Saves now (⌘S, or Retry after a failure).
    public func save() async {
        await performSave(.edits)
    }

    /// Saves pending edits now rather than when the autosave timer fires.
    public func flush() async {
        guard hasUnsavedChanges else {
            return
        }
        await performSave(.edits)
    }

    /// Saves pending edits and stops presenting the file. Returns `false`, staying open, while edits remain that couldn't
    /// be saved, unless `discardingChanges`.
    @discardableResult
    public func close(discardingChanges: Bool = false) async -> Bool {
        guard phase != .closed else {
            return true
        }
        if !discardingChanges {
            await flush()
            guard !hasUnsavedChanges else {
                return false
            }
        }
        cancelAutosave()
        phase = .closed
        preview = nil
        state.update { $0.isClosed = true }
        NSFileCoordinator.removeFilePresenter(presenter)
        continuation.finish()
        eventTask?.cancel()
        // A large file's rest may still be parsing, for nothing now.
        openTask?.cancel()
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.continuation.resume() }
        return true
    }

    // MARK: - Saving

    /// Saves for `mode` and waits until the outcome has been applied. Never call it from `handle(_:)`.
    func performSave(_ mode: SaveMode) async {
        cancelAutosave()
        guard phase == .ready else {
            return
        }
        let (sequence, _) = await agent.save(mode, presenter: presenter)
        await waitUntilApplied(sequence)
    }

    /// Waits until the loop has applied the agent finding numbered `sequence`, or the session closed.
    func waitUntilApplied(_ sequence: Int) async {
        guard appliedSequence < sequence, phase != .closed else {
            return
        }
        await withCheckedContinuation { waiters.append((sequence, $0)) }
    }

    /// Records that the finding numbered `sequence` has been applied, releasing calls waiting for it.
    func finishedApplying(_ sequence: Int) {
        appliedSequence = max(appliedSequence, sequence)
        let ready = waiters.filter { $0.sequence <= appliedSequence }
        waiters.removeAll { $0.sequence <= appliedSequence }
        ready.forEach { $0.continuation.resume() }
    }

    func setIncoming(_ version: DiskVersion?) {
        incoming = version
        state.update { values in
            values.hasConflict = version != nil
            if let version {
                values.clearUnreviewed(version.digest)
            }
        }
        if version != nil {
            hasUnsavedEdits = true
        }
    }

    func setDocument(_ document: MarkdownDocument, saved: Bool = false, rereading: Bool = false) {
        self.document = document
        generation += 1
        if rereading {
            rereadGeneration = generation
        }
        let generation = generation
        state.update { values in
            values.document = document
            values.generation = generation
            if saved {
                values.savedGeneration = generation
            }
        }
    }

    /// Applies a saved outcome: the document, now clean, points into what was written when no edit came since. A
    /// document parsed again from what was written may hold other blocks, so it's a new generation, which views showing
    /// the old blocks reload for; otherwise the blocks are the same, and only where their text lives changed (and that
    /// text, read back without blanks Markdown can't hold at a line's ends, which an editor's next commit takes back
    /// within its bounds).
    func applySaved(_ serialized: SerializedDocument, generation saved: Int) {
        saveFailure = nil
        var replaced = false
        if saved == generation, phase == .ready {
            if serialized.isReparsed {
                // An input method composing (or source mode's typing) on the blocks the views show would lose them; the
                // model takes up what the file reads back once that settles (`hasUncommittedEdits`).
                if hasUncommittedEdits {
                    heldReparse = (serialized.document, generation)
                } else {
                    setDocument(serialized.document, saved: true, rereading: true)
                    replaced = true
                }
            } else {
                document = serialized.document
                state.update { $0.document = serialized.document }
            }
        }
        hasUnsavedEdits = state.snapshot.savedGeneration != generation || incoming != nil
        if replaced {
            onDocumentReplaced?()
        }
    }

    /// Takes up what waited for uncommitted edits, once they've landed or been taken back: the file's turn to read-only,
    /// and a save's read-back, unless an edit came since (whose own save reads back).
    private func takeUpHeld() {
        guard phase == .ready else {
            return
        }
        if let reason = heldReadOnlyReason {
            turnReadOnly(reason)
        }
        if let held = heldReparse {
            heldReparse = nil
            if held.generation == generation {
                setDocument(held.document, saved: true, rereading: true)
                hasUnsavedEdits = state.snapshot.savedGeneration != generation || incoming != nil
                onDocumentReplaced?()
            }
        }
    }

    /// The file stopped being writable (`reason`), or can be written again (`nil`). Saves stop at once, since a write
    /// would only fail (and fail another app's coordinated read that asks for one); editing stops only once uncommitted
    /// edits (an input method's composition, source mode's typing) have landed, which would otherwise be refused, and
    /// lost, as a change on disk waits for them. Writable again, edits from before the turn save as any edits do.
    ///
    /// A file found undecodable makes the session read-only only while the text it shows is that file's lossy decoding
    /// (`adopt`). Beside the person's own text (a conflict held over it) it says nothing of whether the file can be
    /// written, so it's taken as writable: a write over it (Keep Mine) finds out, and fails visibly if it can't.
    func turnReadOnly(_ found: ReadOnlyReason?) {
        let reason = found == .undecodable && (heldReadOnlyReason ?? readOnlyReason) != .undecodable ? nil : found
        let wasReadOnly = state.snapshot.isReadOnly
        if wasReadOnly != (reason != nil) {
            state.update { $0.isReadOnly = reason != nil }
        }
        if wasReadOnly, reason == nil, hasUnsavedEdits {
            scheduleAutosave()
        }
        guard reason == nil || !hasUncommittedEdits else {
            heldReadOnlyReason = reason
            return
        }
        heldReadOnlyReason = nil
        if readOnlyReason != reason {
            readOnlyReason = reason
            if reason != nil {
                // The read-only notice says why nothing saves now; a failure from before would sit beside it, and
                // retrying it can't clear it.
                saveFailure = nil
            }
        }
    }

    // MARK: - Autosave

    func scheduleAutosave() {
        let size = document?.source.bytes.count ?? 0
        autosaveTask?.cancel()
        autosaveTask = timer(after: AutosavePolicy.delay(forByteCount: size))
        if deadlineTask == nil {
            deadlineTask = timer(after: AutosavePolicy.maximumDelay(forByteCount: size))
        }
    }

    private func timer(after delay: Duration) -> Task<Void, Never> {
        Task { [weak self, clock] in
            do {
                try await clock.sleep(for: delay)
            } catch {
                return
            }
            guard let self else {
                return
            }
            guard !hasUncommittedEdits else {
                isAutosaveWaiting = true
                // Both spent: the save waits for the edits to land, and the other timer, left sleeping, would save again
                // later, at a deadline the next edits didn't set.
                cancelAutosave()
                return
            }
            await performSave(.edits)
        }
    }

    func cancelAutosave() {
        autosaveTask?.cancel()
        deadlineTask?.cancel()
        autosaveTask = nil
        deadlineTask = nil
    }

    // MARK: - Loading

    private func load() async {
        guard phase == .loading else {
            return
        }
        NSFileCoordinator.addFilePresenter(presenter)
        let file: LoadedMarkdownFile
        do {
            file = try await agent.load(presenter: presenter)
        } catch MarkdownFileError.binary {
            fail(.binary)
            return
        } catch {
            fail(.unreadable(error.localizedDescription))
            return
        }
        let parsed: MarkdownDocument?
        if let start = await parsePreview(file.source) {
            guard phase == .loading else {
                return
            }
            preview = start.document
            parsed = await parseRest(file.source, start)
        } else {
            parsed = await MarkdownParser.parseInBackground(file.source)
        }
        guard let parsed, phase == .loading else {
            return
        }
        adopt(parsed, from: file, digest: nil)
        preview = nil
        phase = .ready
        // Started only now, so notices that arrived while loading wait in the stream until there's a document.
        eventTask = Task { [weak self, events] in
            for await event in events {
                await self?.handle(event)
            }
        }
    }

    private func fail(_ failure: DocumentLoadFailure) {
        guard phase == .loading else {
            return
        }
        phase = .failed(failure)
    }

    /// Makes `parsed` the document, as read from `file`, with nothing unsaved. `digest` names the change on disk this
    /// reviews; a newer one the agent has found since keeps saves stopped until it's applied too. A reload passes the
    /// parse with the identities of blocks that didn't change already adopted (`adoptingIdentitiesInBackground(from:)`),
    /// so the editor keeps its place and caret.
    func adopt(_ parsed: MarkdownDocument, from file: LoadedMarkdownFile, digest: Data?) {
        readOnlyReason = file.readOnlyReason
        heldReadOnlyReason = nil
        // The document is the file's now: nothing unsaved is left to fail.
        saveFailure = nil
        state.update { values in
            values.encoding = file.encoding
            values.isReadOnly = file.readOnlyReason != nil
            if let digest {
                values.clearUnreviewed(digest)
            }
        }
        setDocument(parsed, saved: true)
        hasUnsavedEdits = false
    }
}
