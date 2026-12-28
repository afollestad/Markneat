import MarkneatKit

/// The app's handle on the rendered view, one per open file: it carries the file's undo history and remembers its place
/// while the view is off screen, as when source mode replaces it, so coming back returns to the same block.
@MainActor
public final class EditorController {
    /// Applies an edit to the file's document wherever the app keeps it, returning the document after it, or `nil` when
    /// it couldn't: the file stopped being editable, or its document is no longer `documentGeneration` (a reload
    /// replaced it), so the edit's leaf indices don't fit. The rendered view edits only through this. `changesFile`, read
    /// after the change, is false for the caret's empty paragraph at the document's end, which the file holds nothing of
    /// (`DocumentSession.edit(_:changesFile:)`), unless blanks a save left out were taken back (`takeModelText(into:)`).
    public var commit: ((_ change: (inout MarkdownDocument) -> Void, _ changesFile: () -> Bool) -> MarkdownDocument?)?
    /// Whether `commit` would take an edit now. Undo and Redo ask first: the undo manager hands its step over whether
    /// or not the edit lands, so a step `commit` refused would be gone.
    public var acceptsEdits: (() -> Bool)?
    /// Called after each edit the rendered view commits.
    public var onEdit: (() -> Void)?
    /// Called as an input method starts or stops composing in a block, whose marked text isn't in the document yet.
    public var onComposingChange: ((Bool) -> Void)?
    /// Called as whole blocks become selected (Esc) or stop being, which Edit ▸ Duplicate acts on.
    public var onBlockSelectionChange: ((Bool) -> Void)?
    /// Called whenever the caret or selection moves, or what shows selected changes with the keyboard elsewhere, which
    /// the status bar's count follows (`selectedWordCount()`).
    public var onSelectionChange: (() -> Void)?
    /// Called as the view goes back to one it replaced, inside SwiftUI's update: that one may have the keyboard already,
    /// so nothing else says `keyboard` changed.
    public var onViewReturn: (() -> Void)?
    /// Called as VoiceOver reads the text, on the Mac only; iOS counts it in `NotesActivity`.
    public var onVoiceOverRead: (() -> Void)?
    /// Opens a link by its destination as written (`LinkTarget`).
    public var onOpenLink: ((String) -> Void)?
    /// Told when a block shows an image from the web this document may not load yet (`allowsRemoteImages`).
    public var onBlockedRemoteImages: (() -> Void)?
    /// The workspace's tags, most used first, which the front matter header suggests as a tag is added.
    public var workspaceTags: (() -> [String])?
    /// Asks the person for image files to insert (Insert ▸ Image…), or none when they cancel.
    public var chooseImages: (() async -> ChosenImages)?
    /// Opens the canvas (Insert ▸ Sketch…) `width` points wide, on `editing` or a new sketch, giving back what the
    /// person drew, or `nil` when they cancel or change nothing.
    public var drawSketch: ((_ editing: SketchFile?, _ width: CGFloat) async -> SketchFile?)?
    /// Runs from the canvas opening until its sketch is in, or isn't.
    package var sketching: Task<Void, Never>?
    /// Reads the sketch to edit, before the canvas opens on it, unless cancelled.
    package var readingSketch: Task<Void, Never>?
    /// The images last set coming in (`BlockListEngine.insert(_:held:named:orAt:)`), which the next wait for, so images go in in
    /// the order they came, whichever list they were asked for in.
    package var imageImport: Task<Bool, Never>?
    /// Where images still being chosen, or dropped and still loading, were asked for (`BlockListEngine.keepImagePlace()`).
    /// Here rather than in what waits for them, for a locked note's text to go with the note.
    package var imagePlace: InsertPlace?
    /// Told as images pasted, dropped, or inserted start coming in (`BlockListEngine.insert(_:held:named:orAt:)`), which the app shows
    /// once they take a while.
    public var onImportingImages: ((ImageImportProgress) -> Void)?
    /// Told how many images, or a sketch, didn't go in, unless the person cancelled them: iOS has no beep to say so.
    public var onImagesRefused: ((Int) -> Void)?
    /// Told when a sketch's image can't be read to edit, or holds no drawing, as `onImagesRefused` is.
    public var onSketchRefused: (() -> Void)?
    /// What takes images brought into the file into its share, when another person shares it with this account
    /// (`AssetClaim`), asked as a drop lands and as each batch's turn comes.
    public var assetClaim: (() -> (any AssetClaim)?)?
    /// What a locked file is sealed with, as images brought into it are; asked as `assetClaim` is.
    public var noteKey: (() -> NoteKey?)?
    #if DEBUG
    /// A demo screenshot's: the first image on screen shows its resize handle with no pointer over it.
    public var showsImageHandle = false
    #endif
    /// The Format and Insert items a block's or the canvas's context menu shows, made afresh for each menu: the app's,
    /// so their titles and key equivalents are the menu bar's.
    public var contextMenuItems: (() -> [PlatformMenuItem])?
    /// Called when a block's context menu (Spelling and Grammar) turns spell or grammar checking on or off.
    public var onSpellingChange: ((Bool) -> Void)?
    public var onGrammarChange: ((Bool) -> Void)?
    /// The words Ignore Spelling ignored in the file, in every block of it (`BlockListView+Spelling.swift`), and in source
    /// mode when the app hands its controller the same.
    public let ignoredWords = IgnoredWords()
    /// The app's generation of the document the view shows. `commit` checks it, since an edit made against an older
    /// document's blocks would land on other ones.
    public var documentGeneration: Int?
    /// The file's undo history in the rendered view. `EditHistory` groups each step itself, so it doesn't group by event.
    public let undoManager: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }()
    /// What the undo history's steps keep alive, which it bounds (`UndoMemory`).
    package let undoMemory = UndoMemory()
    /// Counts the saves that read the file back as other blocks while undo kept its steps (`takeUndo(from:to:reread:)`).
    package private(set) var rereads = 0
    package private(set) weak var engine: BlockListEngine?
    private struct Replaced {
        weak var engine: BlockListEngine?
        /// `documentGeneration` as it was for the document it shows.
        var generation: Int?
    }
    /// The views `engine` was before, oldest first, until they're dismantled (`SourceEditorController.replaced`).
    private var replaced: [Replaced] = []
    /// A caret to place once the view shows its document, or a range to select there, with the document it counts in
    /// when that isn't the view's (`select(from:to:in:)`).
    private var pendingCaret: DocumentPosition?
    package private(set) var pendingSelection: PendingSelection?
    /// The leaf at the top of the last view shown, and how far into it (which segment, and into that) the view was
    /// scrolled.
    private var place: BlockListPlace?
    /// Where the view's top was in a preview's stand-in for the rest of the file, past every block, when it was last
    /// shown: no block to come back to, only how far down.
    private var restTop: CGFloat?
    /// Where `restorePlace(in:)` put the view showing the file (`BlockListEngine.topPlace()`), to tell whether the person
    /// has scrolled since (`placeWaitingCaret(_:waited:in:)`).
    private var placeShown: BlockListPlace?
    /// Whether `pendingCaret`, and `pendingFocusCaret`, waited while a large file's start showed
    /// (`BlockListEngine.isComplete`). Only then does `placeShown` tell a scroll: a view put at its place before it had a
    /// size moves as it gets one, and a short file then settles at its top.
    private var caretWaited = false
    private var focusCaretWaited = false
    /// Set when undo was forgotten while the manager was putting a step back (`resetUndo()`): the rest of the step puts
    /// back nothing (`EditHistory.restore`).
    private(set) var forgetsUndoAfterStep = false
    /// The view takes the keyboard once it's in a window, with the caret here when there is one.
    package private(set) var pendingFocus = false
    private var pendingFocusCaret: (position: DocumentPosition, document: MarkdownDocument?)?

    public init() {}

    /// Shows the file in `engine`'s list. A host calls it again once the whole file replaces a preview, and calls
    /// `applyPendingFocus()` and `applyPendingCaret()` as the list enters a window: until both, neither can apply.
    /// `generation`, for a view new to this controller, is that of the document it shows (`adopt(generation:)`).
    package func attach(_ engine: BlockListEngine, adopting generation: Int? = nil) {
        var shown = documentGeneration
        if let generation {
            adopt(generation: generation)
        }
        // SwiftUI can make a view before it dismantles the one it replaces.
        if let old = self.engine, old !== engine {
            let adopted = documentGeneration
            letGo(of: old)
            // What just landed, as a new tag, came after SwiftUI handed over the document: typed into without it, the text
            // would go into other blocks.
            if documentGeneration != adopted {
                engine.setDocument(old.document)
                shown = documentGeneration
            }
            replaced.append(Replaced(engine: old, generation: shown))
        }
        self.engine = engine
        engine.controller = self
        applyPendingFocus()
        applyPendingCaret()
    }

    /// Takes `generation` as the document a newly attached view shows. An undo history made against another (a reload,
    /// or source mode's edits, landed while no view showed the file) is forgotten: its snapshots don't fit.
    package func adopt(generation: Int) {
        if documentGeneration != generation {
            resetUndo()
        }
        documentGeneration = generation
    }

    /// Forgets the undo history. In the middle of undo or redo (a reload landing as the step is shown, where an input
    /// method turns the run loop), the manager can't drop its steps, which would throw as the step ends: it drops them
    /// once it has (`stepDidEnd()`).
    public func resetUndo() {
        engine?.history.breakTypingRun()
        guard !undoManager.isUndoing, !undoManager.isRedoing else {
            forgetsUndoAfterStep = true
            return
        }
        undoManager.removeAllActions()
    }

    /// Undo or redo is over: forgets the history, if a reload asked to meanwhile (`resetUndo()`). A caller of the
    /// manager's undo or redo that didn't call it would leave every later step put back as nothing.
    func stepDidEnd() {
        if forgetsUndoAfterStep {
            forgetsUndoAfterStep = false
            undoManager.removeAllActions()
        }
    }

    /// Keeps the undo history as the view goes from showing generation `shown` to `generation`, when that only re-reads
    /// the one before it (a save the file read back as other blocks, `reread`, `DocumentSession.rereadGeneration`): each
    /// step is a whole earlier document, which still says what it said. Forgets the history otherwise, as for a reload.
    /// A step made before the re-read puts its document back whole (`rereads`, `EditHistory.restore`): showing it from
    /// the leaf it changed on assumes the blocks before that leaf are the ones it left, which a re-read can change.
    package func takeUndo(from shown: Int?, to generation: Int, reread: Int?) {
        if reread == generation, shown == generation - 1 {
            rereads += 1
            engine?.history.breakTypingRun()
        } else {
            resetUndo()
        }
    }

    /// Commits an input method's composition, and a value being typed in the front matter header, so neither is lost to a
    /// mode switch, a file switch, or a save before quitting. (A reload waits for a composition on its own: it counts as an
    /// uncommitted edit, `onComposingChange`.)
    public func finishComposition() {
        engine?.host.commitMarkedText()
        engine?.commitFrontMatterValue()
    }

    /// Lands a new tag or field typed in the front matter header, which ends its input, as the file goes: not in
    /// `finishComposition`, as a save or a pause in typing would take the keyboard from it.
    public func finishFrontMatterInput() {
        engine?.finishFrontMatterEditing(discarding: false)
    }

    /// Shows `document`, of generation `generation`, in place of what the view shows, keeping its place and the caret's
    /// block: what `commit` does when the document changed under the view. Whether undo survives is
    /// `takeUndo(from:to:reread:)`'s to say.
    public func show(_ document: MarkdownDocument?, generation: Int, reread: Int? = nil) {
        // Read first: swapping can hand the keyboard on, which an input method answers while the run loop turns, and
        // SwiftUI's update for the same generation would move it there.
        let shown = documentGeneration
        // Before undo's count of re-reads moves on: this ends a Writing Tools session, whose step, made against the
        // blocks shown until now, must be put back whole.
        engine?.setDocument(document)
        // Only now: anything committed while the view swapped was made against the old blocks, and is refused.
        documentGeneration = generation
        takeUndo(from: shown, to: generation, reread: reread)
    }

    /// Shows `document`, of generation `generation`, as the app replaces the one the view shows, rather than at SwiftUI's
    /// next update: a keystroke handled before then would be made against the old blocks, and refused. A view made
    /// later takes the document SwiftUI hands it.
    public func showReplacement(_ document: MarkdownDocument?, generation: Int, reread: Int?) {
        guard engine != nil, documentGeneration != generation else {
            return
        }
        show(document, generation: generation, reread: reread)
    }

    /// Puts the caret at the start of the document, now or once it's on screen, giving an empty one a paragraph to type
    /// in.
    public func placeCaretAtStart() {
        placeCaret(at: DocumentPosition(index: 0, offset: 0))
    }

    /// Puts the caret at `position`, now or once the view shows the document.
    public func placeCaret(at position: DocumentPosition) {
        pendingSelection = nil
        pendingCaret = position
        caretWaited = false
        applyPendingCaret()
    }

    /// Whether an input method is composing in the view, or one just emptied left a change not yet in the document
    /// (`BlockListEngine.isComposing`), or a front matter value being typed differs from it (`BlockListEngine.frontMatterHoldsValue`).
    public var isComposing: Bool {
        guard let engine else {
            return false
        }
        return engine.isComposing || engine.frontMatterHoldsValue
    }

    /// Selects from `start` to `end` and scrolls it into view, giving the view the keyboard, now or once the view shows
    /// the document: a workspace search's match. Should something else have taken the keyboard by then (the person went
    /// back to the search field while the file loaded), it's only scrolled to: a selection taking the keyboard there
    /// would take typing meant elsewhere, over the match.
    ///
    /// `start` and `end` count in `document` (the view's own when `nil`), the session's, which a save re-bases without blanks
    /// the view's keeps: they're carried into the view's as it shows them (`MarkdownDocument.position(of:in:endingRange:)`).
    public func select(from start: DocumentPosition, to end: DocumentPosition, in document: MarkdownDocument? = nil) {
        pendingCaret = nil
        pendingSelection = PendingSelection(start: start, end: end, document: document)
        applyPendingCaret()
    }

    /// Scrolls block `id` (leaf `leaf` when the outline was read, which a later edit may have moved) to the top of the
    /// view, putting the caret at its start. Returns whether the block was found.
    @discardableResult
    public func jump(toBlock id: BlockID, near leaf: Int) -> Bool {
        guard let engine, let document = engine.document, let found = DocumentOutline.leaf(of: id, near: leaf, in: document) else {
            return false
        }
        engine.scroll(toLeaf: found)
        if engine.isEditable {
            engine.placeCaretOrTakeKeyboard(at: DocumentPosition(index: found, offset: 0))
        } else {
            engine.host.giveKeyboardToCanvas()
        }
        return true
    }

    /// Places the caret or selection asked for once the view shows the whole document. A selection that finds the
    /// keyboard held by something other than the document's text (the find bar, a link card's or the slash menu's field
    /// count as other) is only scrolled to (`select(from:to:in:)`), after one more look (`lookingAgain`), as for
    /// `applyPendingFocus(lookingAgain:)`.
    package func applyPendingCaret(lookingAgain: Bool = true) {
        if pendingCaret != nil, engine?.isComplete == false {
            caretWaited = true
        }
        // A preview's blocks stop short of the file, where the caret or selection may be.
        guard pendingCaret != nil || pendingSelection != nil, let engine, engine.host.isInWindow, engine.isComplete,
              let document = engine.document else {
            return
        }
        if let range = pendingSelection {
            pendingSelection = nil
            let last = document.leaves.count - 1
            guard last >= 0 else {
                return
            }
            let given = range.document ?? document
            // Within the document the view shows now (a reload may have changed it), in leaves' content (`contentPosition(ofShown:)`).
            func clamped(_ position: DocumentPosition) -> DocumentPosition {
                let index = min(max(position.index, 0), last)
                let shown = engine.length(ofLeaf: index)
                let length = position.offset > shown ? document.content(at: index).length : shown
                return DocumentPosition(index: index, offset: min(max(position.offset, 0), length))
            }
            let start = clamped(document.position(of: range.start, in: given))
            let end = max(start, clamped(document.position(of: range.end, in: given, endingRange: range.end != range.start)))
            if !engine.host.keyboardIsFree, !engine.host.listHasKeyboard {
                if lookingAgain {
                    pendingSelection = range
                    Task { @MainActor [weak self] in
                        self?.applyPendingCaret(lookingAgain: false)
                    }
                } else {
                    engine.reveal(engine.item(holding: start))
                }
                return
            }
            // Its blocks mounted first: their views can show spaces a save dropped.
            engine.placeCaret(at: start)
            engine.mountingInPlace(end, upstream: true) {
                let shownStart = engine.shownPosition(ofContent: start)
                engine.select(anchor: shownStart, focus: end == start ? shownStart : engine.shownPosition(ofContent: end, endingRange: true))
            }
            engine.reveal(engine.item(holding: end, upstream: true))
            engine.reveal(engine.item(holding: start))
            return
        }
        guard let caret = pendingCaret, engine.isEditable else {
            return
        }
        pendingCaret = nil
        engine.ensureABlock()
        placeWaitingCaret(caret, waited: caretWaited, in: engine)
        caretWaited = false
    }

    /// Puts a caret asked for before the view could take it at `caret`, scrolling to it, unless the person has scrolled
    /// since the view showed the file (through a large file's start while the rest parsed): then at the start of the
    /// first block in view, where they're reading, with no scroll back (`BlockListEngine.placeCaretInView()`).
    private func placeWaitingCaret(_ caret: DocumentPosition, waited: Bool, in engine: BlockListEngine) {
        if waited, let shown = placeShown, let top = engine.topPlace(),
           top.leaf != shown.leaf || top.segment != shown.segment || abs(top.offset - shown.offset) >= 1 {
            engine.placeCaretInView()
        } else {
            engine.placeCaretOrTakeKeyboard(at: engine.caretPastFrontMatterHeader(caret))
        }
    }

    /// Gives the rendered view the keyboard, with the caret at `caret` when there is one, now or once it's on screen,
    /// but only if nothing else has the keyboard then: the sidebar keeps it, and a request made for a view that never
    /// appeared doesn't take it from whatever has it by the time one does.
    ///
    /// `caret` is an offset in what the view shows, or with `document`, in that document, carried into the view's as
    /// `select(from:to:in:)` carries a range.
    public func focus(at caret: DocumentPosition? = nil, in document: MarkdownDocument? = nil) {
        // A newer place for the caret than a selection still waiting for the view.
        if caret != nil {
            pendingSelection = nil
        }
        pendingFocus = true
        pendingFocusCaret = caret.map { ($0, document) }
        focusCaretWaited = false
        applyPendingFocus()
    }

    /// Insert ▸ `command`, from outside the view; false, doing nothing, with no view or where the command can't act.
    public func insert(_ command: InsertCommand) -> Bool {
        guard let engine, engine.canInsertBlock(command) else {
            return false
        }
        engine.insertBlock(command)
        return true
    }

    /// Takes the keyboard from the view, landing a composition, as it's about to go (⌘/ to source mode): a key handled
    /// before SwiftUI removes it would edit the document after source mode took its text, and source mode's next commit
    /// would replace it.
    public func releaseKeyboard() {
        guard let engine, engine.host.listHasKeyboard else {
            return
        }
        finishFrontMatterInput()
        engine.host.resignKeyboard()
    }

    /// Something else holding the keyboard when the view arrives may be on its way out: SwiftUI adds the new view
    /// before it removes the one it replaces, so the outgoing source editor still has it. One more look, once that
    /// update is done, tells it from the sidebar or a field that keeps it.
    package func applyPendingFocus(lookingAgain: Bool = true) {
        if pendingFocus, pendingFocusCaret != nil, engine?.isComplete == false {
            focusCaretWaited = true
        }
        // A preview of a large file's start takes no caret; the whole file, once it's shown, does (`attach`).
        guard pendingFocus, let engine, engine.isComplete, engine.host.isInWindow else {
            return
        }
        guard engine.host.keyboardIsFree else {
            if lookingAgain {
                Task { @MainActor [weak self] in
                    self?.applyPendingFocus(lookingAgain: false)
                }
            } else {
                pendingFocus = false
                pendingFocusCaret = nil
                focusCaretWaited = false
            }
            return
        }
        pendingFocus = false
        if let caret = pendingFocusCaret, engine.isEditable, let shown = engine.document {
            var position = caret.position
            if let given = caret.document {
                // Where the block shows it, a space or two along from the model's text after a save.
                let carried = shown.position(of: position, in: given)
                engine.mountingInPlace(carried) {
                    position = engine.shownPosition(ofContent: carried)
                }
            }
            placeWaitingCaret(position, waited: focusCaretWaited, in: engine)
        } else {
            engine.host.giveKeyboardToCanvas()
        }
        pendingFocusCaret = nil
        focusCaretWaited = false
    }

    /// Lets go of a view being dismantled, going back to the last one it replaced that hasn't been.
    package func detach(_ engine: BlockListEngine) {
        replaced.removeAll { $0.engine == nil || $0.engine === engine }
        guard self.engine === engine else {
            return
        }
        letGo(of: engine)
        guard let last = replaced.popLast(), let next = last.engine else {
            return
        }
        // First: a reload landing as the keyboard moves has to reach it.
        self.engine = next
        next.takeOver(from: engine, showingItsDocument: last.generation != documentGeneration)
        restorePlace(in: next)
        applyPendingFocus()
        applyPendingCaret()
        carryCaret(from: engine, to: next)
        onSelectionChange?()
        onViewReturn?()
    }

    /// Shows an edit committed in `engine` in the view that replaced it, before SwiftUI's next update: typed into without
    /// it, that one would put its own text back.
    func editDidLand(in engine: BlockListEngine) {
        guard let current = self.engine, current !== engine else {
            return
        }
        current.setDocument(engine.document)
        if let index = replaced.firstIndex(where: { $0.engine === engine }) {
            replaced[index].generation = documentGeneration
        }
    }

    private func letGo(of engine: BlockListEngine) {
        // A composition still open, or a front matter value being typed, lands in this file before the view goes: a
        // closing window takes the view down before the app's own commit (`finishComposition`) can reach it.
        engine.host.commitMarkedText()
        engine.commitFrontMatterValue()
        engine.finishFrontMatterEditing(discarding: false)
        // A Writing Tools session under way becomes its undo step while the history is still this controller's.
        engine.writingTools.personWillEdit()
        keepPlace(in: engine)
        placeShown = nil
        self.engine = nil
    }

    /// Keeps where `engine` shows the file, unless its document went first, as a note's does when it locks.
    package func keepPlace(in engine: BlockListEngine) {
        guard engine.document != nil else {
            return
        }
        // One that never had a size stands in the narrowest column, where an image is too short to be as far into.
        place = engine.pendingPlace?.place ?? engine.topPlace()
        restTop = engine.isInRest ? engine.host.viewport.minY : nil
    }

    /// Scrolls to where this controller's file was last shown (as far down, when that was past a preview's blocks), or to
    /// its top when it hasn't been.
    package func restorePlace(in engine: BlockListEngine) {
        if let restTop {
            engine.scroll(toTop: restTop)
        } else {
            engine.scroll(to: place)
        }
        placeShown = engine.topPlace()
    }
}
