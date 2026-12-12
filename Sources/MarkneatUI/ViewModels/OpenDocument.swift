import Foundation
import MarkneatEditorCore
import MarkneatKit
import Observation

/// The file a window has open: its session, or word that another window has it, plus the source editor showing it.
///
/// Source mode commits typing to the session by re-parsing the text off the main actor, a short pause after the last
/// keystroke. Until a commit lands, and while an input method composes in either mode, the session holds
/// `hasUncommittedEdits`, so a change on disk becomes a conflict rather than a reload that would throw the typing away;
/// `commitPendingText()` lands both at once before a flush, file switch, close, or quit.
@MainActor
@Observable
package final class OpenDocument {
    package enum Content {
        case session(DocumentSession)
        /// Another window shows this file.
        case elsewhere(SessionOwner)
    }

    static let commitDelay = Duration.milliseconds(250)

    package let content: Content
    /// How many times the editor took the session's text: on opening, then once per reload.
    private(set) var textLoads = 0

    /// Whether whole blocks are selected in the rendered view, which Edit ▸ Duplicate copies.
    package private(set) var hasBlockSelection = false
    /// Whether the rendered view has shown an image from the web it wasn't allowed to load, which a banner offers to.
    package private(set) var blocksRemoteImages = false
    /// Whether the person let this file load images from the web: read from the workspace's state as it opens, so the
    /// editor doesn't follow every other change to that state.
    package var allowsRemoteImages = false

    /// Whether the editor holds the session's text yet.
    var isTextLoaded: Bool {
        textLoads > 0
    }

    /// The file's headings, for the outline inspector, as of the last `refreshHeadings(waiting:)`.
    package private(set) var headings: [OutlineHeading] = []
    /// Whether `headings` has been read yet, so the outline tells a file with none from one it hasn't read.
    package private(set) var hasReadHeadings = false
    /// The front matter's `title`, as `followFrontMatter(in:clock:_:)` follows it.
    private(set) var frontMatterTitle: String?
    /// Told the front matter's tags as the file loads, then as they change.
    @ObservationIgnored var onTagsChange: (@MainActor ([String]) -> Void)?
    /// Told the file's task count as it loads, then as it changes (`OpenDocument+Tasks.swift`).
    @ObservationIgnored var onTasksChange: (@MainActor (TaskProgress) -> Void)?
    /// The words in the rendered view's selection, while it has one, for the status bar.
    package private(set) var selectedWords: Int?
    /// How long the outline waits after an edit before reading the headings again.
    static let outlineDelay = Duration.milliseconds(300)

    func noteBlockedRemoteImages() {
        if !blocksRemoteImages {
            blocksRemoteImages = true
        }
    }
    @ObservationIgnored package let editor = SourceEditorController()
    /// The rendered view's handle, which keeps the place in the file while source mode shows instead.
    @ObservationIgnored package let renderedEditor = EditorController()
    @ObservationIgnored private let clock: any Clock<Duration>
    /// Called after each keystroke, and when the session follows its file to a new URL.
    @ObservationIgnored private let onTextChange: @MainActor () -> Void
    @ObservationIgnored private let onMove: @MainActor (URL) -> Void
    @ObservationIgnored private var followers: [Task<Void, Never>] = []
    @ObservationIgnored private var commitTimer: Task<Void, Never>?
    @ObservationIgnored private var inFlightCommit: Task<Bool, Never>?
    /// Numbers commits, so one clears `inFlightCommit` only while it's still the one in flight.
    @ObservationIgnored private var commitNumber = 0
    /// Counts keystrokes and loads of the text, so a commit knows whether more came while it parsed, and a search match
    /// whether the text it was placed in is still the editor's.
    @ObservationIgnored private(set) var revision = 0
    /// Source mode's typing that hasn't reached the session yet, which only a commit of the editor's text lands.
    @ObservationIgnored private var hasPendingText = false {
        didSet { updateUncommitted() }
    }
    /// An input method composing in either mode, whose marked text isn't in the document yet.
    @ObservationIgnored private var isComposing = false {
        didSet { updateUncommitted() }
    }
    /// The selection's count, worked out once the edit or move that changed it has finished.
    @ObservationIgnored private var countingSelection: Task<Void, Never>?
    /// The session's `contentGeneration` the headings were read at.
    @ObservationIgnored private var headingsGeneration: Int?
    @ObservationIgnored private var loadedReloadCount: Int?
    /// The session's `contentGeneration` the editor's text was loaded at: edits in the rendered view since make it
    /// stale for source mode. `nil` once a written-out baseline goes (`needsText`), so the text loads afresh.
    @ObservationIgnored private var loadedGeneration: Int?
    /// The document whose source is the editor's text: what was loaded, then each commit; `nil` once source mode goes
    /// with no typing left to commit, when it was written out for unsaved edits (`baselineIsWrittenOut`). The caret maps
    /// between modes through its leaves' source ranges.
    @ObservationIgnored private(set) var sourceBaseline: MarkdownDocument?
    /// Whether `sourceBaseline` is the session's document written out afresh for unsaved edits, a copy of the file's
    /// size beside the session's, which source mode going lets go of.
    @ObservationIgnored private var baselineIsWrittenOut = false
    /// Source mode's text for the session's document of a generation and reload, written out off the main actor
    /// (`prepareText()`), which the next `loadText` takes instead of writing it out there.
    @ObservationIgnored private(set) var preparedSource: PreparedSource?

    init(
        content: Content,
        clock: any Clock<Duration>,
        onTextChange: @escaping @MainActor () -> Void,
        onMove: @escaping @MainActor (URL) -> Void
    ) {
        self.content = content
        self.clock = clock
        self.onTextChange = onTextChange
        self.onMove = onMove
        // A word ignored in one mode isn't marked in the other.
        editor.ignoredWords = renderedEditor.ignoredWords
        editor.onTextChange = { [weak self] in
            self?.textDidChange()
        }
        if case .session(let session) = content {
            connectEdits(to: session)
            renderedEditor.onEdit = onTextChange
            renderedEditor.onComposingChange = { [weak self] composing in
                self?.composingChanged(composing)
            }
            editor.onComposingChange = { [weak self] composing in
                guard let self else {
                    return
                }
                // Typing a pause left for the composition (`commitPendingText(finishingCompositions:)`) lands with it,
                // and with what it put in or took out, a pause from now.
                if !composing, hasPendingText {
                    scheduleCommit()
                }
                composingChanged(composing)
            }
            renderedEditor.onBlockSelectionChange = { [weak self] selected in
                self?.hasBlockSelection = selected
            }
            renderedEditor.onSelectionChange = { [weak self] in
                self?.selectionChanged()
            }
        }
    }

    /// Routes the rendered view's edits to `session`, refused while they'd land on blocks it no longer has, and shows the
    /// view each document the session takes that the view didn't make.
    private func connectEdits(to session: DocumentSession) {
        renderedEditor.acceptsEdits = { [weak session, weak renderedEditor] in
            guard let session, let renderedEditor else {
                return false
            }
            return session.isEditable && renderedEditor.documentGeneration == session.contentGeneration
        }
        renderedEditor.commit = { [weak session, weak renderedEditor] change, changesFile in
            guard let session, let renderedEditor, session.isEditable else {
                return nil
            }
            // The view's blocks are the document of the generation it last showed. A reload, or a save the file
            // read back differently from, has replaced them since; the edit's leaf indices would land on other
            // blocks, so it's refused and the view shows the document as it is (`acceptsEdits` says the same).
            guard renderedEditor.documentGeneration == session.contentGeneration else {
                // On the next turn, not inside the keystroke (or undo) that asked: that would recycle the view
                // AppKit is still editing.
                Task { @MainActor [weak session, weak renderedEditor] in
                    guard let session, let renderedEditor, renderedEditor.documentGeneration != session.contentGeneration else {
                        return
                    }
                    renderedEditor.show(session.document, generation: session.contentGeneration, reread: session.rereadGeneration)
                }
                return nil
            }
            session.edit(change, changesFile: changesFile())
            renderedEditor.documentGeneration = session.contentGeneration
            return session.document
        }
        session.onDocumentReplaced = { [weak session, weak renderedEditor] in
            guard let session, let renderedEditor else {
                return
            }
            renderedEditor.showReplacement(session.document, generation: session.contentGeneration, reread: session.rereadGeneration)
        }
    }

    package var session: DocumentSession? {
        if case .session(let session) = content {
            return session
        }
        return nil
    }

    /// Whether source mode shows the file, so the editor needs its text. Decoding a large file into a string is skipped
    /// while only the rendered view shows it, and done as soon as source mode does, again whenever the rendered view
    /// changed the document since. A document written out afresh for unsaved edits goes with source mode, and is
    /// written out again if it comes back.
    @ObservationIgnored var needsText = false {
        didSet {
            if needsText, let session, session.phase == .ready,
               session.reloadCount != loadedReloadCount || session.contentGeneration != loadedGeneration {
                loadText(from: session, reloadCount: session.reloadCount)
            } else if !needsText, baselineIsWrittenOut, !hasPendingText {
                sourceBaseline = nil
                baselineIsWrittenOut = false
                loadedGeneration = nil
            }
        }
    }

    /// Loads the text once the session is ready and source mode needs it, and again on every reload; reports moves, and
    /// follows the front matter and the task count.
    package func start() {
        guard let session, followers.isEmpty else {
            return
        }
        followers.append(Task { [weak self, session] in
            let changes = Observations { [session] in (session.phase, session.reloadCount, session.url) }
            var lastURL = session.url
            for await (phase, reloadCount, url) in changes {
                guard let self else {
                    return
                }
                // The rendered view forgets its undo history itself as it shows a reloaded document
                // (`MarkdownEditorView`); a reset from here would arrive a turn late, after the next keystroke's step.
                if phase == .ready, reloadCount != loadedReloadCount {
                    if needsText {
                        loadText(from: session, reloadCount: reloadCount)
                    } else if hasPendingText {
                        // Source typing a reload replaced (Use Theirs) can't be committed any more; it goes with the
                        // text it was typed into, as in `finishEditing`. Source mode loads the new text when it shows.
                        hasPendingText = false
                    }
                }
                if url != lastURL {
                    lastURL = url
                    onMove(url)
                }
            }
        })
        followers.append(Self.followFrontMatter(in: session, clock: clock) { [weak self] fields in
            guard let self else {
                return false
            }
            onTagsChange?(fields?.tags ?? [])
            let title = fields?.title
            if title != frontMatterTitle {
                frontMatterTitle = title
            }
            return true
        })
        followers.append(Self.followTasks(in: session, clock: clock) { [weak self] in self?.onTasksChange?($0) })
    }

    func stop() {
        countingSelection?.cancel()
        countingSelection = nil
        followers.forEach { $0.cancel() }
        commitTimer?.cancel()
        followers = []
        commitTimer = nil
    }

    /// Commits whatever was typed and not yet committed, and returns once the session has it: source mode's text, and
    /// either mode's composition, unless `finishingCompositions` is off (a pause in typing, which leaves a composition
    /// to the person). Source mode's text waits for its composition, which isn't chosen yet and has taken out what it
    /// began over (a selection): its end commits them together. One begun while this waits stays open, and holds the
    /// session (`hasUncommittedEdits`).
    func commitPendingText(finishingCompositions: Bool = true) async {
        if finishingCompositions {
            renderedEditor.finishComposition()
            editor.finishComposition()
        }
        // A composition the view no longer holds (its block gone) isn't coming back.
        isComposing = renderedEditor.isComposing || editor.isComposing
        commitTimer?.cancel()
        commitTimer = nil
        // One commit at a time: callers that arrive while one parses wait for it, then the first of them to look
        // starts the next, for typing that came meanwhile.
        while true {
            if let inFlightCommit {
                _ = await inFlightCommit.value
                continue
            }
            // The editor shows the version the session last loaded, or a reload's text hasn't reached it yet.
            guard let session, hasPendingText, session.isEditable, !editor.isComposing, loadedReloadCount == session.reloadCount else {
                return
            }
            commitNumber += 1
            let number = commitNumber
            // Read now, with the keystroke and reload it's as of: the task starts on a later turn, after a key perhaps,
            // or a composition's start.
            let text = editor.currentText()
            let target = revision
            let reloads = session.reloadCount
            let commit = Task {
                let committed = await commitOnce(text, at: target, of: reloads, to: session)
                if commitNumber == number {
                    inFlightCommit = nil
                }
                return committed
            }
            inFlightCommit = commit
            // A commit that didn't land waits on a reload, which clears the typing it was for.
            guard await commit.value else {
                return
            }
        }
    }

    /// An input method's composition opened or closed in either mode. Until it's committed, a change on disk is a
    /// conflict rather than a reload that would take it. Its end is told on the next turn, outside the input method's
    /// call: the session then takes up what waited for it (a save's read-back) and has the view show that at once
    /// (`onDocumentReplaced`), which it can't while AppKit is still editing the view.
    private func composingChanged(_ composing: Bool) {
        guard composing else {
            // Every keystroke in the rendered view reports one's end.
            guard isComposing else {
                return
            }
            Task { [weak self] in
                guard let self else {
                    return
                }
                isComposing = renderedEditor.isComposing || editor.isComposing
            }
            return
        }
        isComposing = true
    }

    /// Stops a commit that's waiting for typing to pause; what was typed stays uncommitted and tracked.
    func cancelPendingCommit() {
        commitTimer?.cancel()
        commitTimer = nil
    }

    /// Commits what was typed and stops following the session, as the window closes. Typing aimed at text a reload had
    /// already replaced (the reload just hadn't reached the editor) goes, as the reload would have taken it. Only for a
    /// window that's going: a file staying open must keep following its session.
    func finishEditing() async {
        renderedEditor.finishFrontMatterInput()
        await commitPendingText()
        stop()
        if let session, hasPendingText, loadedReloadCount != session.reloadCount {
            hasPendingText = false
        }
        // The views are going, and any composition the rendered one held with them; source mode's landed as typed.
        isComposing = false
    }

    private func loadText(from session: DocumentSession, reloadCount: Int) {
        guard let document = session.document else {
            return
        }
        loadedReloadCount = reloadCount
        loadedGeneration = session.contentGeneration
        commitTimer?.cancel()
        revision += 1
        hasPendingText = false
        let prepared = preparedSource
        preparedSource = nil
        let source = if let prepared, prepared.generation == session.contentGeneration, prepared.reloads == session.reloadCount {
            prepared.source
        } else {
            Self.source(of: document, unsaved: session.hasUnsavedChanges)
        }
        sourceBaseline = source.document
        baselineIsWrittenOut = !source.document.leaves.isIdentical(to: document.leaves)
        editor.load(source.text)
        textLoads += 1
    }

    /// Whether showing source mode now would write the document out on the main actor to load its text: it has unsaved
    /// edits since the text was loaded, and nothing written out for them yet (`prepareText()`).
    var textNeedsPreparing: Bool {
        guard let session, session.phase == .ready, session.document != nil, session.hasUnsavedChanges,
              session.reloadCount != loadedReloadCount || session.contentGeneration != loadedGeneration else {
            return false
        }
        guard let preparedSource else {
            return true
        }
        return preparedSource.generation != session.contentGeneration || preparedSource.reloads != session.reloadCount
    }

    /// Writes the session's unsaved edits out for source mode before it shows, off the main actor, where a large
    /// document's would stall it. Not by saving them, which would have the switch wait on the disk (a slow volume, or
    /// another app coordinating the file).
    func prepareText() async {
        guard let session, textNeedsPreparing, let document = session.document else {
            return
        }
        // Kept with the generation and reload it's of: `loadText` passes it over once an edit or reload lands.
        let (generation, reloads) = (session.contentGeneration, session.reloadCount)
        let source = await Self.sourceInBackground(of: document)
        preparedSource = PreparedSource(generation: generation, reloads: reloads, source: source)
    }

    /// Lets go of text `prepareText()` wrote out for a switch to source mode that didn't happen.
    func dropPreparedText() {
        preparedSource = nil
    }

    /// Reads the file's headings again, off the main actor, unless they're current; `waiting` first lets typing pause, as
    /// the outline asks again on every edit (the first read doesn't wait).
    package func refreshHeadings(waiting: Bool) async {
        if waiting, headingsGeneration != nil {
            do {
                try await clock.sleep(for: Self.outlineDelay)
            } catch {
                return
            }
        }
        guard let session, let document = session.document else {
            return
        }
        let generation = session.contentGeneration
        guard generation != headingsGeneration else {
            return
        }
        let found = await DocumentOutline.headingsInBackground(of: document)
        // An edit landed meanwhile; the outline asks again for it.
        guard session.contentGeneration == generation, !Task.isCancelled else {
            return
        }
        headingsGeneration = generation
        if found != headings {
            headings = found
        }
        if !hasReadHeadings {
            hasReadHeadings = true
        }
    }

    /// The selection moved: its count is worked out on the next turn, once, however many moves this turn made.
    private func selectionChanged() {
        guard countingSelection == nil else {
            return
        }
        countingSelection = Task { [weak self] in
            guard let self else {
                return
            }
            countingSelection = nil
            let words = renderedEditor.selectedWordCount()
            if words != selectedWords {
                selectedWords = words
            }
        }
    }

    /// The session holds uncommitted edits while either mode has some.
    private func updateUncommitted() {
        session?.hasUncommittedEdits = hasPendingText || isComposing
    }

    private func textDidChange() {
        guard let session, session.isEditable else {
            return
        }
        revision += 1
        hasPendingText = true
        scheduleCommit()
        onTextChange()
    }

    /// Commits source mode's text once typing pauses.
    private func scheduleCommit() {
        commitTimer?.cancel()
        commitTimer = Task { [weak self, clock] in
            do {
                try await clock.sleep(for: Self.commitDelay)
            } catch {
                return
            }
            // A composition is left to the person: finishing it would cut it short (unconverted text, its candidates
            // gone). Its end commits what waited for it.
            await self?.commitPendingText(finishingCompositions: false)
        }
    }

    /// Commits `text`, the editor's as of keystroke `target` into the text of reload `reloads`; returns whether it
    /// reached the session.
    private func commitOnce(_ text: String, at target: Int, of reloads: Int, to session: DocumentSession) async -> Bool {
        // Blocks the typing didn't touch keep their identities, so the rendered view keeps its place on the way back.
        // Saves can rebase the document meanwhile, which keeps identities, so the one before the parse still serves.
        let previous = session.document
        let parsed = await MarkdownParser.parseInBackground(SourceBuffer(text)).adoptingIdentitiesInBackground(from: previous)
        // A reload replaced the text meanwhile; this parse is of text no longer shown.
        guard session.reloadCount == reloads, loadedReloadCount == reloads, session.isEditable else {
            return false
        }
        session.edit { $0 = parsed }
        sourceBaseline = session.document
        baselineIsWrittenOut = false
        // The text is this document: the rendered view's edits since are what make it stale.
        loadedGeneration = session.contentGeneration
        if revision == target {
            hasPendingText = false
        }
        return true
    }
}
