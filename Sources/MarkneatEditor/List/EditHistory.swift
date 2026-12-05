import AppKit
import MarkneatKit

/// The rendered view's undo: one step per structural edit (Return, a merge), and one per run of typing in a block.
///
/// Steps keep whole documents rather than inverse operations: the leaves are a persistent B-tree, so a snapshot shares
/// every node the edits after it didn't touch, and undo restores it exactly. A save re-bases the document on the bytes it
/// wrote, which shares nothing, so steps from before a save keep that earlier version alive, bytes and tree; the controller
/// bounds what they keep (`UndoMemory`). A run of typing ends when the caret is moved by hand, when another block is typed
/// in, or at a structural edit.
@MainActor
final class EditHistory {
    weak var list: BlockListView?
    /// The block the current run of typing is in.
    private(set) var typingRun: BlockID?
    /// Set while a step is put back, whose own changes aren't steps.
    private var isRestoring = false
    /// Set while `asOneStep` runs: whether the group its steps join is open yet.
    private var joinsOneStep: Bool?
    /// Whether the undo or redo under way registered a step yet: the steps one puts back, a group of the manager's, register
    /// their opposites as one group too (`UndoMemory` counts groups).
    private var replayRegistered = false

    var undoManager: UndoManager? {
        list?.controller?.undoManager
    }

    /// Records the document before a keystroke, once per run of typing in `block`, with the block's own selection it
    /// replaced, if any.
    func recordTyping(in block: BlockID, before document: MarkdownDocument, start: Int, caret: DocumentPosition?, selection: DocumentSelection?) {
        guard typingRun != block, !isRestoring else {
            return
        }
        typingRun = block
        var snapshot = EditSnapshot(document: document, start: start, caret: caret)
        snapshot.ownSelection = selection
        register(snapshot, named: "Typing")
    }

    func recordStructural(_ snapshot: EditSnapshot, named name: String = "Typing") {
        typingRun = nil
        guard !isRestoring else {
            return
        }
        register(snapshot, named: name)
    }

    func breakTypingRun() {
        typingRun = nil
    }

    /// An undo or redo is about to put a group of steps back (`BlockListView.undo()` and `redo()`, the manager's only
    /// callers).
    func replayWillStart() {
        replayRegistered = false
    }

    /// Typing in `block` from here on joins the step just recorded, as typing over a selection joins its deletion.
    func continueTypingRun(in block: BlockID) {
        typingRun = block
    }

    /// The steps `edits` records undo and redo as one: a key over a selection deletes it, then acts at the caret
    /// left (Return splits there), each a step of its own, which one undo would only take back half of. The group
    /// opens with the first step, since the manager keeps an empty one as a step that undoes nothing.
    func asOneStep(_ edits: () -> Void) {
        guard joinsOneStep == nil, let undoManager, !undoManager.isUndoing, !undoManager.isRedoing else {
            edits()
            return
        }
        joinsOneStep = false
        defer {
            // Unless undo was forgotten meanwhile (`EditorController.resetUndo()`, as the keyboard moved), which closed it.
            if joinsOneStep == true, undoManager.groupingLevel > 0 {
                undoManager.endUndoGrouping()
                list?.controller?.undoMemory.trim(undoManager, current: list?.document)
            }
            joinsOneStep = nil
        }
        edits()
    }

    /// Each step is a group of its own (the manager doesn't group by event: two edits in one turn of the run loop,
    /// as a script or a test makes, are still two steps). Restoring a snapshot registers the document it replaces,
    /// which the manager, mid-undo, files as the redo.
    ///
    /// A step outlives this view when the controller's file shows in another (`EditorController`), and the manager
    /// keeps no hold on a step's target: the step's own token is its target, which its closure holds, and it's put
    /// back through whichever view shows the file then.
    private func register(_ snapshot: EditSnapshot, named name: String) {
        guard let controller = list?.controller else {
            return
        }
        let undoManager = controller.undoManager
        let grouped = !undoManager.isUndoing && !undoManager.isRedoing
        // Into the group `asOneStep` opened, unless undo was forgotten meanwhile, which closed it.
        let joinsPrevious = grouped ? joinsOneStep == true && undoManager.groupingLevel > 0 : replayRegistered
        if !grouped {
            replayRegistered = true
        }
        if grouped {
            if joinsOneStep == false {
                undoManager.beginUndoGrouping()
                joinsOneStep = true
            }
            undoManager.beginUndoGrouping()
        }
        var snapshot = snapshot
        snapshot.rereads = controller.rereads
        let step = controller.undoMemory.step(keeping: snapshot.document, onRedoStack: undoManager.isUndoing, joinsPrevious: joinsPrevious)
        undoManager.registerUndo(withTarget: step) { [weak controller, step] _ in
            withExtendedLifetime(step) {
                controller?.listView?.history.restore(snapshot)
            }
        }
        undoManager.setActionName(name)
        if grouped {
            undoManager.endUndoGrouping()
            // Once the step is whole: `asOneStep` trims as it closes its group.
            if joinsOneStep == nil {
                controller.undoMemory.trim(undoManager, current: list?.document)
            }
        }
    }

    /// Puts `snapshot` back, registering the document it replaces as the opposite step. A composition still open is
    /// committed first, into that document, not as a step of its own. A restore the app refuses (the file stopped
    /// being editable, or was reloaded) registers nothing, since nothing changed.
    private func restore(_ snapshot: EditSnapshot) {
        // Nor once a reload landed as an earlier action of the same step was put back: what it shows replaced the
        // document the rest of the step was made against (`EditorController.resetUndo()`).
        guard let list, list.controller?.forgetsUndoAfterStep != true else {
            return
        }
        isRestoring = true
        defer { isRestoring = false }
        list.commitMarkedText()
        typingRun = nil
        guard let current = list.document else {
            return
        }
        let caret = list.caretPosition()
        let selection = list.selection
        let blocks = list.blockSelection
        let ownSelection = list.keyboardBlockSelection()
        let name = (undoManager?.isUndoing == true ? undoManager?.undoActionName : undoManager?.redoActionName) ?? "Typing"
        // Across a save that read the file back as other blocks, either way, the two documents' blocks needn't line up.
        let showsWhole = snapshot.showsWhole || snapshot.rereads != list.controller?.rereads
        // The span shown afresh, as `commitEdit(diffing:span:)` clamped it to the leaves the view had.
        var shown = snapshot.span
        let committed: MarkdownDocument?
        if showsWhole {
            committed = list.commitEdit(replacingWhole: { $0 = snapshot.document })
        } else if snapshot.diffs {
            let result = list.commitEdit(diffing: { $0 = snapshot.document }, span: snapshot.span)
            committed = result?.document
            shown = result?.span
        } else if let touched = snapshot.touched {
            committed = list.commitEdit(changing: touched) { $0 = snapshot.document }
        } else {
            committed = list.commitEdit(touching: snapshot.start, changesFile: snapshot.changesFile) { $0 = snapshot.document }
        }
        // A reload that landed as the step was shown (`BlockListView.apply`) forgot undo, and the opposite step would put
        // back what it replaced.
        guard let committed, list.document?.leaves.isIdentical(to: committed.leaves) == true else {
            return
        }
        var reverse = EditSnapshot(
            document: current,
            start: snapshot.start,
            caret: caret,
            selection: selection,
            blocks: blocks,
            touched: snapshot.touched
        )
        reverse.ownSelection = ownSelection
        reverse.diffs = snapshot.diffs
        reverse.showsWhole = showsWhole
        reverse.changesFile = snapshot.changesFile
        // The same leaves, as they stand in the document this put back.
        reverse.span = shown.map { BlockListView.mirrored($0, by: snapshot.document.leaves.count - current.leaves.count) }
        register(reverse, named: name)
        selectAgain(snapshot, in: list)
    }

    /// What was selected as `snapshot` was noted comes back selected, in view. A step noted without a caret (the canvas
    /// had the keyboard) still leaves one, at the start of its block, so typing goes on.
    private func selectAgain(_ snapshot: EditSnapshot, in list: BlockListView) {
        if let blocks = snapshot.blocks {
            list.selectBlocks(blocks)
        } else if let selection = snapshot.selection {
            list.reselect(selection, inItsBlock: false)
        } else if let selection = snapshot.ownSelection {
            list.reselect(selection, inItsBlock: true)
        } else {
            list.placeCaretOrTakeKeyboard(at: snapshot.caret ?? DocumentPosition(index: snapshot.start, offset: 0))
        }
    }
}

/// What the undo history keeps alive, one file's worth. Each save re-bases the document on the bytes it wrote, so a step
/// from before a save holds the file as it was then; unbounded, a long session on a large file would keep a copy per
/// save. Past `budget` bytes of such earlier versions, the oldest steps go, as many groups of them as it takes (steps that
/// undo as one, `EditHistory.asOneStep`, are one group, as the manager counts them), though the latest earlier version
/// always stays, so a step back across the last save still works however large the file.
@MainActor
final class UndoMemory {
    /// Bytes of earlier versions of the file undo may keep: dozens of saves' worth of an ordinary note, one of a file of
    /// a hundred megabytes.
    static let defaultBudget = 256 * 1_024 * 1_024

    let budget: Int

    init(budget: Int = UndoMemory.defaultBudget) {
        self.budget = budget
    }

    /// One step's token, which the step's closure holds: it lives exactly as long as the manager keeps the step.
    final class Step {
        /// The version of the file the step keeps (its source buffer), and about what keeping it costs.
        let version: Int
        let cost: Int
        let isOnRedoStack: Bool
        /// Whether the step is in the same group of the manager's as the one made before it, undone with it.
        let joinsPrevious: Bool

        init(version: Int, cost: Int, isOnRedoStack: Bool, joinsPrevious: Bool) {
            self.version = version
            self.cost = cost
            self.isOnRedoStack = isOnRedoStack
            self.joinsPrevious = joinsPrevious
        }
    }

    private struct WeakStep {
        weak var step: Step?
    }

    private var steps: [WeakStep] = []

    func step(keeping document: MarkdownDocument, onRedoStack: Bool, joinsPrevious: Bool = false) -> Step {
        let source = document.source
        let cost = source.bytes.count + source.lineStarts.count * MemoryLayout<Int>.stride + document.leaves.count * MemoryLayout<Leaf>.stride
        let step = Step(version: Self.version(of: document), cost: cost, isOnRedoStack: onRedoStack, joinsPrevious: joinsPrevious)
        steps.append(WeakStep(step: step))
        return step
    }

    /// Drops the oldest steps while the versions of the file they keep, other than `current`'s, cost more than the
    /// budget: how many is worked out in one pass, oldest first, a group at a time (the manager's `levelsOfUndo` counts
    /// groups, and a key over a selection makes two steps in one), each version's cost going with its last step, and
    /// then they go at once; the manager lets go of what it drops at once.
    func trim(_ manager: UndoManager, current: MarkdownDocument?) {
        let undoSteps = liveUndoSteps()
        let currentVersion = current.map(Self.version(of:))
        var remaining: [Int: Int] = [:]
        var costs: [Int: Int] = [:]
        for step in undoSteps where step.version != currentVersion {
            remaining[step.version, default: 0] += 1
            costs[step.version] = step.cost
        }
        var total = costs.values.reduce(0, +)
        var dropped = 0
        var droppedGroups = 0
        while total > budget, remaining.count > 1 {
            var end = dropped + 1
            while end < undoSteps.count, undoSteps[end].joinsPrevious {
                end += 1
            }
            // The newest group always stays.
            guard end < undoSteps.count else {
                break
            }
            var left = remaining
            var freed = 0
            for step in undoSteps[dropped..<end] {
                guard let count = left[step.version] else {
                    continue
                }
                if count == 1 {
                    left[step.version] = nil
                    freed += costs[step.version] ?? 0
                } else {
                    left[step.version] = count - 1
                }
            }
            // Nor would a group whose steps keep every earlier version left go.
            guard !left.isEmpty else {
                break
            }
            remaining = left
            total -= freed
            dropped = end
            droppedGroups += 1
        }
        guard droppedGroups > 0 else {
            return
        }
        manager.levelsOfUndo = Self.groupCount(of: undoSteps) - droppedGroups
        manager.levelsOfUndo = 0
    }

    /// How many groups the manager holds on its undo stack, as the steps it keeps tell.
    var undoGroupCount: Int {
        Self.groupCount(of: liveUndoSteps())
    }

    /// The steps the manager keeps on its undo stack, oldest first.
    private func liveUndoSteps() -> [Step] {
        steps.removeAll { $0.step == nil }
        return steps.compactMap(\.step).filter { !$0.isOnRedoStack }
    }

    /// The oldest step starts a group whatever it joined, since what it joined is gone.
    private static func groupCount(of undoSteps: [Step]) -> Int {
        undoSteps.isEmpty ? 0 : 1 + undoSteps.dropFirst().count { !$0.joinsPrevious }
    }

    /// The version of the file `document` is of: the identity of the buffer its leaves point into, which every edit
    /// between two saves shares.
    private static func version(of document: MarkdownDocument) -> Int {
        document.source.bytes.withUnsafeBufferPointer { Int(bitPattern: $0.baseAddress) }
    }
}

/// What the history needs to remember about an edit: the document before it, the first leaf it touched, and the
/// caret or selection before it. An edit that changed scattered leaves in place (Replace All) lists them in `touched`,
/// so putting it back refreshes those alone.
struct EditSnapshot {
    let document: MarkdownDocument
    let start: Int
    let caret: DocumentPosition?
    /// The list's selection.
    var selection: DocumentSelection?
    /// The selection in the text view of the block that had the keyboard, where the list had none.
    var ownSelection: DocumentSelection?
    var blocks: BlockSelection?
    var touched: [Int]?
    /// Whether the edit could change leaves anywhere, so putting it back finds them by comparing documents
    /// (`BlockListView.commitEdit(diffing:)`).
    var diffs = false
    /// For an edit that `diffs`, the leaves putting it back shows afresh, in the document it's put back over: found once,
    /// as the edit was made, since a save in between would make comparing the documents find every leaf changed.
    var span: Range<Int>?
    /// `EditorController.rereads` when the step was recorded: a step from before a save read the file back as other
    /// blocks is put back whole.
    var rereads = 0
    /// Whether putting the step back shows the document afresh whole: the opposite of one that was.
    var showsWhole = false
    /// Whether the edit changed what the file holds: putting back one that didn't (the empty paragraph made for the caret
    /// at the document's end, `BlockListView.addPlaceholder(inLastBlock:named:)`), or its opposite, doesn't either, so the
    /// file isn't marked edited for it (`EditorController.commit`).
    var changesFile = true
}

/// Edit ▸ Undo and Redo, from a block or the canvas, through the controller's undo manager, which holds the history's
/// steps, and the selections putting a step back selects again.
extension BlockListView {
    /// `view`'s own selection, when it has one rather than a caret, as places in the list: what undoing an edit that
    /// replaces it selects again.
    func ownSelection(in view: TextBlockView) -> DocumentSelection? {
        let range = view.selectedRange()
        guard range.length > 0, let item = item(of: view) else {
            return nil
        }
        let leafIndex = index.leaf(ofItem: item)
        let anchor = view.anchorLocation == NSMaxRange(range) ? NSMaxRange(range) : range.location
        let focus = anchor == range.location ? NSMaxRange(range) : range.location
        return DocumentSelection(
            anchor: DocumentPosition(index: leafIndex, offset: Self.modelOffset(anchor, in: view)),
            focus: DocumentPosition(index: leafIndex, offset: Self.modelOffset(focus, in: view))
        )
    }

    /// The own selection of the block with the keyboard (`ownSelection(in:)`).
    func keyboardBlockSelection() -> DocumentSelection? {
        (window?.firstResponder as? TextBlockView).flatMap(ownSelection(in:))
    }

    /// Selects `selection` again, as undo puts a step back, its start's line scrolled into view (not the top of a block
    /// taller than the view). One that was a block's own (`inItsBlock`) is its own again, in a rendered block's source,
    /// where it was made: as the list's selection, a rendered block would be taken whole, and typing would replace all of
    /// it. In a block too large to show whole by now (the step is from before a save), it's put back as a caret there,
    /// which isn't one: a selection the list held there would be out of sight, yet typing would replace it.
    func reselect(_ selection: DocumentSelection, inItsBlock: Bool) {
        // Put back, not moved up or down: the next ↑ or ↓ starts from here.
        stickyX = nil
        if inItsBlock {
            revealSource(ofLeaf: selection.anchor.index)
            guard holdsCaret(selection.anchor.index) else {
                placeCaretOrTakeKeyboard(at: selection.start)
                return
            }
        }
        let start = index.firstItem(ofLeaf: selection.start.index)
        if mounted[start] == nil {
            reveal(start)
        }
        select(anchor: selection.anchor, focus: selection.focus)
        if holdsCaret(selection.start.index), let view = mounted[start]?.view {
            view.scrollRangeToVisible(NSRange(location: Self.viewLocation(selection.start.offset, in: view), length: 0))
        } else {
            reveal(start)
        }
    }

    /// Edit ▸ Undo, from a block or the canvas. A composition is committed first rather than lost to the snapshot undo
    /// puts back: into the current run of typing when it's in that run's block (so this undo takes both), or else as
    /// a step of its own.
    func undo() {
        guard isEditable, let controller else {
            return
        }
        let manager = controller.undoManager
        commitMarkedText()
        // Asked once the composition has landed, an edit of its own: a step handed to a commit that refuses it is gone.
        guard controller.acceptsEdits?() != false else {
            NSSound.beep()
            return
        }
        // A Writing Tools session under way becomes its step first, so this undoes it.
        writingTools.personWillEdit()
        history.replayWillStart()
        manager.undo()
        controller.stepDidEnd()
    }

    /// Edit ▸ Redo, which waits for a composition to end, as TextEdit's does: landed first, the composition (or what one
    /// emptied left, `TextBlockView.awaitsReadBack`) would be an edit of its own, which leaves nothing to redo.
    func redo() {
        guard isEditable, let controller else {
            return
        }
        guard !isComposing else {
            NSSound.beep()
            return
        }
        let manager = controller.undoManager
        guard controller.acceptsEdits?() != false else {
            NSSound.beep()
            return
        }
        writingTools.personWillEdit()
        history.replayWillStart()
        manager.redo()
        controller.stepDidEnd()
    }

    /// Whether Edit ▸ Undo or Redo can run here, titled for the step it would undo; `nil` for any other item.
    func validateUndo(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        guard let manager = controller?.undoManager else {
            return nil
        }
        switch item.action {
        case #selector(TextBlockView.undo(_:)):
            (item as? NSMenuItem)?.title = manager.undoMenuItemTitle
            return isEditable && manager.canUndo
        case #selector(TextBlockView.redo(_:)):
            (item as? NSMenuItem)?.title = manager.redoMenuItemTitle
            return isEditable && manager.canRedo && !isComposing
        default:
            return nil
        }
    }
}
