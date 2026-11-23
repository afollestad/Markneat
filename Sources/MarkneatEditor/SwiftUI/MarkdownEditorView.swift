import AppKit
import MarkneatKit
import SwiftUI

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
    /// Opens a link ⌘-clicked, or opened from its card, by its destination as written (`LinkTarget`).
    public var onOpenLink: ((String) -> Void)?
    /// Told when a block shows an image from the web this document may not load yet (`allowsRemoteImages`).
    public var onBlockedRemoteImages: (() -> Void)?
    /// Asks the person for image files to insert (Insert ▸ Image…), or none when they cancel.
    public var chooseImages: (() async -> [URL])?
    #if DEBUG
    /// A demo screenshot's: the first image on screen shows its resize handle with no pointer over it.
    public var showsImageHandle = false
    #endif
    /// The Format and Insert items a block's or the canvas's context menu shows, made afresh for each menu: the app's,
    /// so their titles and key equivalents are the menu bar's.
    public var contextMenuItems: (() -> [NSMenuItem])?
    /// The app's generation of the document the view shows: as `MarkdownEditorView` hands one over, and as `commit`
    /// returns the view's own edits. `commit` checks it, since an edit made against an older document's blocks would
    /// land on other ones.
    public var documentGeneration: Int?
    /// The file's undo history in the rendered view, which blocks and the canvas hand Edit ▸ Undo to. `EditHistory`
    /// groups each step itself, so it doesn't group by event.
    public let undoManager: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }()
    /// What the undo history's steps keep alive, which it bounds (`UndoMemory`).
    let undoMemory = UndoMemory()
    /// Counts the saves that read the file back as other blocks while undo kept its steps (`takeUndo(from:to:reread:)`).
    /// A step made before one puts its document back whole, as a reload shows a file (`EditHistory`): showing it from
    /// the leaf it changed on assumes the blocks before that leaf are the ones it left, which a re-read can change.
    private(set) var rereads = 0
    weak var listView: BlockListView?
    /// A caret to place once the view shows its document, as for a new file, or a range to select there, as for a
    /// workspace search's match, with the document it counts in when that isn't the view's (`select(from:to:in:)`).
    private var pendingCaret: DocumentPosition?
    private(set) var pendingSelection: PendingSelection?
    /// The leaf at the top of the last view shown, and how far into it (which segment, and into that) the view was
    /// scrolled.
    private var place: BlockListPlace?
    /// Where the view's top was in a preview's stand-in for the rest of the file, past every block, when it was last
    /// shown: no block to come back to, only how far down.
    private var restTop: CGFloat?
    /// Where `restorePlace(in:)` put the view showing the file (`BlockListView.topPlace()`), to tell whether the person
    /// has scrolled since (`placeWaitingCaret(_:waited:in:)`).
    private var placeShown: BlockListPlace?
    /// Whether `pendingCaret`, and `pendingFocusCaret`, waited while a large file's start showed
    /// (`BlockListView.isComplete`), which the person may have scrolled through meanwhile. Only then does `placeShown`
    /// tell a scroll: a view put at its place before it had a size moves as it gets one, and a short file then settles
    /// at its top.
    private var caretWaited = false
    private var focusCaretWaited = false
    /// Set when undo was forgotten while the manager was putting a step back (`resetUndo()`): the rest of the step (a
    /// group's other actions) puts back nothing over what replaced the document (`EditHistory.restore`).
    private(set) var forgetsUndoAfterStep = false
    /// The view takes the keyboard once it's in a window, with the caret here when there is one.
    private(set) var pendingFocus = false
    private var pendingFocusCaret: (position: DocumentPosition, document: MarkdownDocument?)?

    public init() {}

    func attach(_ view: BlockListView) {
        listView = view
        view.controller = self
        applyPendingFocus()
        applyPendingCaret()
    }

    /// Takes `generation` as the document a newly attached view shows. The undo history was made against the one the
    /// controller last showed; when that isn't this one (a reload, or source mode's edits, landed while no view showed
    /// the file), its snapshots don't fit, and it's forgotten.
    func adopt(generation: Int) {
        if documentGeneration != generation {
            resetUndo()
        }
        documentGeneration = generation
    }

    /// Forgets the undo history, as after a reload or a switch from source mode, whose snapshots no longer apply. In the
    /// middle of undo or redo (a reload landing as the step is shown, where an input method turns the run loop), the
    /// manager can't drop its steps, which would throw as the step ends: it drops them once it has (`stepDidEnd()`).
    public func resetUndo() {
        listView?.history.breakTypingRun()
        guard !undoManager.isUndoing, !undoManager.isRedoing else {
            forgetsUndoAfterStep = true
            return
        }
        undoManager.removeAllActions()
    }

    /// Undo or redo is over: forgets the history, if a reload asked to meanwhile (`resetUndo()`). `BlockListView.undo()`
    /// and `redo()`, the manager's only callers, call it; one that didn't would leave every later step put back as nothing.
    func stepDidEnd() {
        if forgetsUndoAfterStep {
            forgetsUndoAfterStep = false
            undoManager.removeAllActions()
        }
    }

    /// Keeps the undo history as the view goes from showing generation `shown` to `generation`, when that only re-reads
    /// the one before it (a save the file read back as other blocks, `reread`, `DocumentSession.rereadGeneration`): each
    /// step is a whole earlier document, which still says what it said. Forgets it otherwise, as for a reload.
    func takeUndo(from shown: Int?, to generation: Int, reread: Int?) {
        if reread == generation, shown == generation - 1 {
            rereads += 1
            listView?.history.breakTypingRun()
        } else {
            resetUndo()
        }
    }

    /// Commits an input method's composition, so it isn't lost to a mode switch, a file switch, or a save before
    /// quitting. (A reload waits for it on its own: the composition counts as an uncommitted edit, `onComposingChange`.)
    public func finishComposition() {
        listView?.commitMarkedText()
    }

    /// Shows `document`, of generation `generation`, in place of what the view shows, keeping its place and the caret's
    /// block: what `commit` does when the document changed under the view. Undo goes, as for any document the view
    /// didn't make, unless it only re-reads the one the view showed (`reread`, `takeUndo(from:to:reread:)`).
    public func show(_ document: MarkdownDocument?, generation: Int, reread: Int? = nil) {
        // Read first: swapping can hand the keyboard on, which an input method answers while the run loop turns, and
        // SwiftUI's update for the same generation would move it there.
        let shown = documentGeneration
        // Before undo's count of re-reads moves on: this ends a Writing Tools session, whose step, made against the
        // blocks shown until now, must be put back whole.
        listView?.setDocument(document)
        // Only now: anything committed while the view swapped was made against the old blocks, and is refused.
        documentGeneration = generation
        takeUndo(from: shown, to: generation, reread: reread)
    }

    /// Shows `document`, of generation `generation`, as the app replaces the one the view shows (a reload, a save read
    /// back as other blocks), rather than at SwiftUI's next update: a keystroke handled before then would be made against
    /// the old blocks, and refused. Nothing to do while no view shows the file (one made takes the document SwiftUI hands
    /// it), or once the view shows `generation`.
    public func showReplacement(_ document: MarkdownDocument?, generation: Int, reread: Int?) {
        guard listView != nil, documentGeneration != generation else {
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
    /// (`BlockListView.isComposing`).
    public var isComposing: Bool {
        listView?.isComposing ?? false
    }

    /// Selects from `start` to `end` and scrolls it into view, giving the view the keyboard, now or once the view shows
    /// the document: a workspace search's match, in a file it has just opened. Should something else have taken the
    /// keyboard by then (the person went back to the search field while the file loaded), it's only scrolled to: a
    /// selection taking the keyboard there would take typing meant elsewhere, over the match.
    ///
    /// `start` and `end` count in `document` (the view's own when `nil`), the session's, which a save re-bases without blanks
    /// the view's keeps: they're carried into the view's as it shows them (`MarkdownDocument.position(of:in:endingRange:)`).
    public func select(from start: DocumentPosition, to end: DocumentPosition, in document: MarkdownDocument? = nil) {
        pendingCaret = nil
        pendingSelection = PendingSelection(start: start, end: end, document: document)
        applyPendingCaret()
    }

    /// Scrolls block `id` (leaf `leaf` when the outline was read, which a later edit may have moved) to the top of the
    /// view, putting the caret at its start: an outline entry clicked. Returns whether the block was found.
    @discardableResult
    public func jump(toBlock id: BlockID, near leaf: Int) -> Bool {
        guard let view = listView, let document = view.document, let found = DocumentOutline.leaf(of: id, near: leaf, in: document) else {
            return false
        }
        view.scroll(toLeaf: found)
        if view.isEditable {
            view.placeCaretOrTakeKeyboard(at: DocumentPosition(index: found, offset: 0))
        } else {
            view.window?.makeFirstResponder(view.canvas)
        }
        return true
    }

    /// Places the caret or selection asked for once the view shows the whole document. A selection finds the keyboard
    /// held by something other than the document's text (the find bar, a link card's or the slash menu's field count as
    /// other) only scrolled to, after one more look (`lookingAgain`), as for `applyPendingFocus(lookingAgain:)`: what
    /// has it may be the view SwiftUI is removing.
    func applyPendingCaret(lookingAgain: Bool = true) {
        if pendingCaret != nil, listView?.isComplete == false {
            caretWaited = true
        }
        // A preview's blocks stop short of the file, where the caret or selection may be.
        guard pendingCaret != nil || pendingSelection != nil, let view = listView, view.window != nil, view.isComplete,
              let document = view.document else {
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
                let length = position.offset > view.length(ofLeaf: index) ? document.content(at: index).length : view.length(ofLeaf: index)
                return DocumentPosition(index: index, offset: min(max(position.offset, 0), length))
            }
            let start = clamped(document.position(of: range.start, in: given))
            let end = max(start, clamped(document.position(of: range.end, in: given, endingRange: range.end != range.start)))
            if let window = view.window, let responder = window.firstResponder, responder !== window,
               (responder as? NSView)?.isDescendant(of: view.canvas) != true {
                if lookingAgain {
                    pendingSelection = range
                    Task { @MainActor [weak self] in
                        self?.applyPendingCaret(lookingAgain: false)
                    }
                } else {
                    view.reveal(view.index.firstItem(ofLeaf: start.index))
                }
                return
            }
            // Its blocks mounted first: their views can show spaces a save dropped, a space or two along from the text the
            // match was found in.
            view.placeCaret(at: start)
            view.mountingInPlace(ofLeaf: end.index) {
                let shownStart = view.shownPosition(ofContent: start)
                view.select(anchor: shownStart, focus: end == start ? shownStart : view.shownPosition(ofContent: end, endingRange: true))
            }
            view.reveal(view.index.firstItem(ofLeaf: end.index))
            view.reveal(view.index.firstItem(ofLeaf: start.index))
            return
        }
        guard let caret = pendingCaret, view.isEditable else {
            return
        }
        pendingCaret = nil
        view.ensureABlock()
        placeWaitingCaret(caret, waited: caretWaited, in: view)
        caretWaited = false
    }

    /// Puts a caret asked for before the view could take it at `caret`, scrolling to it, unless the person has scrolled
    /// since the view showed the file (through a large file's start while the rest parsed): then at the start of the
    /// first block in view, where they're reading, with no scroll back (`BlockListView.placeCaretInView()`).
    private func placeWaitingCaret(_ caret: DocumentPosition, waited: Bool, in view: BlockListView) {
        if waited, let shown = placeShown, let top = view.topPlace(),
           top.leaf != shown.leaf || top.segment != shown.segment || abs(top.offset - shown.offset) >= 1 {
            view.placeCaretInView()
        } else {
            view.placeCaretOrTakeKeyboard(at: caret)
        }
    }

    /// Gives the rendered view the keyboard, with the caret at `caret` when there is one, now or once it's on screen, as
    /// when it takes over from source mode, but only if nothing else has the keyboard then: the sidebar keeps it, and a
    /// request made for a view that never appeared doesn't take it from whatever has it by the time one does.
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

    /// Takes the keyboard from the view, landing a composition, as it's about to go (⌘/ to source mode): a key handled
    /// before SwiftUI removes it would edit the document after source mode took its text, and source mode's next commit
    /// would replace it.
    public func releaseKeyboard() {
        guard let view = listView, let window = view.window, let responder = window.firstResponder as? NSView,
              responder.isDescendant(of: view.canvas) else {
            return
        }
        window.makeFirstResponder(nil)
    }

    /// What takes the keyboard back in place of `responder`, which had it before something over the view held it (Quick
    /// Open). A block's view pooled since (a reload, a scroll) may show another block now, where typing would land: the
    /// view takes it then, with no caret, as after a reload. Anything else is `responder` itself.
    public func keyboardReturn(for responder: NSView) -> NSView {
        guard let view = listView, let block = responder as? TextBlockView, block.list === view, view.keyboardBlock !== block else {
            return responder
        }
        return view.canvas
    }

    /// Something else holding the keyboard when the view arrives may be on its way out: SwiftUI adds the new view
    /// before it removes the one it replaces, so the outgoing source editor still has it. One more look, once that
    /// update is done, tells it from the sidebar or a field that keeps it.
    func applyPendingFocus(lookingAgain: Bool = true) {
        if pendingFocus, pendingFocusCaret != nil, listView?.isComplete == false {
            focusCaretWaited = true
        }
        // A preview of a large file's start takes no caret; the whole file, once it's shown, does (`attach`).
        guard pendingFocus, let view = listView, view.isComplete, let window = view.window else {
            return
        }
        guard window.firstResponder == nil || window.firstResponder === window else {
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
        if let caret = pendingFocusCaret, view.isEditable, let shown = view.document {
            var position = caret.position
            if let given = caret.document {
                // Where the block shows it, a space or two along from the model's text after a save.
                let carried = shown.position(of: position, in: given)
                view.mountingInPlace(ofLeaf: carried.index) {
                    position = view.shownPosition(ofContent: carried)
                }
            }
            placeWaitingCaret(position, waited: focusCaretWaited, in: view)
        } else {
            window.makeFirstResponder(view.canvas)
        }
        pendingFocusCaret = nil
        focusCaretWaited = false
    }

    func detach(_ view: BlockListView) {
        guard listView === view else {
            return
        }
        // A composition still open lands in this file before the view goes: a closing window takes the view down
        // before the app's own commit (`finishComposition`) can reach it.
        view.commitMarkedText()
        // A Writing Tools session under way becomes its undo step while the history is still this controller's.
        view.writingTools.personWillEdit()
        place = view.topPlace()
        restTop = view.isInRest ? view.contentView.bounds.minY : nil
        placeShown = nil
        listView = nil
    }

    /// Scrolls to where this controller's file was last shown (as far down, when that was past a preview's blocks), or to
    /// its top when it hasn't been.
    func restorePlace(in view: BlockListView) {
        if let restTop {
            view.scroll(toTop: restTop)
        } else {
            view.scroll(toLeaf: place?.leaf ?? 0, segment: place?.segment ?? 0, offset: place?.offset ?? 0)
        }
        placeShown = view.topPlace()
    }
}

/// The rendered document in SwiftUI: `BlockListView` over `document`, re-shown whenever `generation` changes, except
/// when the change is the view's own edit coming back.
public struct MarkdownEditorView: NSViewRepresentable {
    let document: MarkdownDocument?
    /// Changes whenever `document` does; the document itself isn't compared, which would cost as much as it's large.
    let generation: Int
    /// Whether `document` is the whole file, or a large file's start while the rest parses (`DocumentSession.preview`).
    let isComplete: Bool
    let theme: EditorTheme
    let isEditable: Bool
    /// The file's folder, which images' relative sources resolve in.
    let imageDirectory: URL?
    /// Whether the person let this document load images from the web.
    let allowsRemoteImages: Bool
    /// The last generation that only re-read the one before it (`DocumentSession.rereadGeneration`), which keeps undo.
    let rereadGeneration: Int?
    let controller: EditorController

    public init(
        document: MarkdownDocument?,
        generation: Int,
        isComplete: Bool = true,
        theme: EditorTheme,
        isEditable: Bool = false,
        imageDirectory: URL? = nil,
        allowsRemoteImages: Bool = false,
        rereadGeneration: Int? = nil,
        controller: EditorController
    ) {
        self.document = document
        self.generation = generation
        self.rereadGeneration = rereadGeneration
        self.isComplete = isComplete
        self.theme = theme
        self.isEditable = isEditable
        self.imageDirectory = imageDirectory
        self.allowsRemoteImages = allowsRemoteImages
        self.controller = controller
    }

    public func makeNSView(context: Context) -> BlockListView {
        let view = BlockListView(theme: theme)
        view.isEditable = isEditable
        view.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages)
        view.setDocument(document, complete: isComplete)
        context.coordinator.generation = generation
        controller.adopt(generation: generation)
        controller.attach(view)
        controller.restorePlace(in: view)
        return view
    }

    public func updateNSView(_ view: BlockListView, context: Context) {
        view.setTheme(theme)
        let coordinator = context.coordinator
        // Another controller is another file, whose generations count from the start again: a match means nothing.
        if coordinator.controller !== controller {
            coordinator.controller.detach(view)
            coordinator.controller = controller
            coordinator.generation = generation
            // The new file shows with its own folder's images, rendered once.
            view.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages, renderingAgain: false)
            view.setDocument(document, keepingPlace: false, complete: isComplete)
            controller.adopt(generation: generation)
            controller.attach(view)
            controller.restorePlace(in: view)
        } else if coordinator.generation != generation {
            // What the view shows: the coordinator's lags behind the view's own commits and undos until this update.
            let shownGeneration = controller.documentGeneration
            coordinator.generation = generation
            // The view's own edit, committed through `EditorController.commit`, arrives here as a new generation of
            // the document it already shows, as does a document the app replaced, shown as it was (`showReplacement`).
            if let document, let shown = view.document, document.leaves.isIdentical(to: shown.leaves) {
                view.document = document
            } else {
                // A document the view wasn't shown as the app took it: the whole of a file whose start showed, or a
                // reload, which the history's steps don't fit; or a save the file read back differently from, which they
                // still do. Shown first, as `EditorController.show` does.
                view.setDocument(document, complete: isComplete)
                controller.takeUndo(from: shownGeneration, to: generation, reread: rereadGeneration)
            }
            // Only now: anything committed while the view swapped was made against the old blocks, and is refused.
            controller.documentGeneration = generation
        }
        view.isEditable = isEditable
        view.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages)
        controller.attach(view)
    }

    public static func dismantleNSView(_ view: BlockListView, coordinator: Coordinator) {
        coordinator.controller.detach(view)
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    public final class Coordinator {
        var controller: EditorController
        var generation = 0

        init(controller: EditorController) {
            self.controller = controller
        }
    }
}
