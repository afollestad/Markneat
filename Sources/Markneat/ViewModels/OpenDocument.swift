import Foundation
import MarkneatEditor
import MarkneatKit
import Observation

/// The file a window has open: its session, or word that another window has it, plus the source editor showing it.
///
/// Source mode commits typing to the session by re-parsing the text off the main actor, a short pause after the last
/// keystroke. Until a commit lands the session holds `hasUncommittedEdits`, so a change on disk becomes a conflict
/// rather than a reload that would throw the typing away; `commitPendingText()` lands it at once before a flush, file
/// switch, close, or quit.
@MainActor
@Observable
final class OpenDocument {
    enum Content {
        case session(DocumentSession)
        /// Another window shows this file.
        case elsewhere(SessionOwner)
    }

    static let commitDelay = Duration.milliseconds(250)

    let content: Content
    /// How many times the editor took the session's text: on opening, then once per reload.
    private(set) var textLoads = 0

    /// Whether the editor holds the session's text yet.
    var isTextLoaded: Bool {
        textLoads > 0
    }
    @ObservationIgnored let editor = SourceEditorController()
    /// The rendered view's handle, which keeps the place in the file while source mode shows instead.
    @ObservationIgnored let renderedEditor = EditorController()
    @ObservationIgnored private let clock: any Clock<Duration>
    /// Called after each keystroke, and when the session follows its file to a new URL.
    @ObservationIgnored private let onTextChange: @MainActor () -> Void
    @ObservationIgnored private let onMove: @MainActor (URL) -> Void
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var commitTimer: Task<Void, Never>?
    @ObservationIgnored private var inFlightCommit: Task<Bool, Never>?
    /// Counts keystrokes, so a commit knows whether more came while it parsed.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var loadedReloadCount: Int?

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
        editor.onTextChange = { [weak self] in
            self?.textDidChange()
        }
    }

    var session: DocumentSession? {
        if case .session(let session) = content {
            return session
        }
        return nil
    }

    /// A new file shown in source mode, whatever the window's mode, until it's switched (`WorkspaceWindowModel`): the
    /// rendered view can't take its first line yet.
    var opensInSource = false
    /// Whether source mode shows the file, so the editor needs its text. Decoding a large file into a string is skipped
    /// while only the rendered view shows it, and done as soon as source mode does.
    @ObservationIgnored var needsText = false {
        didSet {
            if needsText, let session, session.phase == .ready, session.reloadCount != loadedReloadCount {
                loadText(from: session, reloadCount: session.reloadCount)
            }
        }
    }

    /// Loads the text once the session is ready and source mode needs it, and again on every reload; reports moves.
    func start() {
        guard let session, watcher == nil else {
            return
        }
        watcher = Task { [weak self, session] in
            let changes = Observations { [session] in (session.phase, session.reloadCount, session.url) }
            var lastURL = session.url
            for await (phase, reloadCount, url) in changes {
                guard let self else {
                    return
                }
                if phase == .ready, reloadCount != loadedReloadCount, needsText {
                    loadText(from: session, reloadCount: reloadCount)
                }
                if url != lastURL {
                    lastURL = url
                    onMove(url)
                }
            }
        }
    }

    func stop() {
        watcher?.cancel()
        commitTimer?.cancel()
        watcher = nil
        commitTimer = nil
    }

    /// Commits whatever was typed and not yet committed, and returns once the session has it.
    func commitPendingText() async {
        commitTimer?.cancel()
        commitTimer = nil
        if let inFlightCommit {
            _ = await inFlightCommit.value
        }
        guard let session, session.hasUncommittedEdits else {
            return
        }
        let commit = Task { await commitOnce(to: session) }
        inFlightCommit = commit
        let committed = await commit.value
        if inFlightCommit == commit {
            inFlightCommit = nil
        }
        // Typing that came while this one parsed; a commit that didn't land waits on a reload, which clears it.
        if committed, session.hasUncommittedEdits, session.isEditable {
            await commitPendingText()
        }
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
        await commitPendingText()
        stop()
        if let session, session.hasUncommittedEdits, loadedReloadCount != session.reloadCount {
            session.hasUncommittedEdits = false
        }
    }

    private func loadText(from session: DocumentSession, reloadCount: Int) {
        guard let document = session.document else {
            return
        }
        loadedReloadCount = reloadCount
        commitTimer?.cancel()
        revision += 1
        session.hasUncommittedEdits = false
        // Just loaded or reloaded, so the document is its source byte for byte.
        editor.load(String(utf8: document.source.bytes))
        textLoads += 1
    }

    private func textDidChange() {
        guard let session, session.isEditable else {
            return
        }
        revision += 1
        session.hasUncommittedEdits = true
        commitTimer?.cancel()
        commitTimer = Task { [weak self, clock] in
            do {
                try await clock.sleep(for: Self.commitDelay)
            } catch {
                return
            }
            await self?.commitPendingText()
        }
        onTextChange()
    }

    /// Returns whether the text reached the session.
    private func commitOnce(to session: DocumentSession) async -> Bool {
        // The editor shows the version the session last loaded, or a reload's text hasn't reached it yet.
        guard loadedReloadCount == session.reloadCount else {
            return false
        }
        let target = revision
        let reloads = session.reloadCount
        let text = editor.currentText()
        let parsed = await MarkdownParser.parseInBackground(SourceBuffer(text))
        // A reload replaced the text meanwhile; this parse is of text no longer shown.
        guard session.reloadCount == reloads, loadedReloadCount == reloads, session.isEditable else {
            return false
        }
        session.edit { $0 = parsed }
        if revision == target {
            session.hasUncommittedEdits = false
        }
        return true
    }
}
