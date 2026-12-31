import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import UIKit

/// Keys into `BlockListEngine`'s (`BlockListEngine+Keys.swift`), which takes those that cross a block's edges; the rest
/// act in the block, as a text view's own keys do.
extension BlockListCanvasUIView: EditorCommandTarget, TableCommandTarget {
    /// None while composing, so the input method keeps its own keys (candidates, segments, Esc to cancel); and none while
    /// an input on the canvas has the keyboard (the front matter header's), the canvas only in its responder chain.
    override var keyCommands: [UIKeyCommand]? {
        isFirstResponder && editedBlock?.hasMarkedText() != true ? Self.editorKeys + Self.formatKeys : nil
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(runTableCommand(_:)) {
            guard isFirstResponder, let engine = list?.engine, let command = TableCommand.of(sender) else {
                return false
            }
            return engine.canApplyTableCommand(command)
        }
        guard action == #selector(runEditorCommand(_:)) else {
            return canPerformEditAction(action) ?? canPerformFindAction(action) ?? super.canPerformAction(action, withSender: sender)
        }
        guard isFirstResponder, let engine = list?.engine, let command = MenuCommand.of(sender) else {
            return false
        }
        return command == .exitCodeBlock ? engine.codeBlockWithCaret() != nil : command.formatCommand.map(engine.canRun) ?? false
    }

    func runEditorCommand(_ sender: UICommand) {
        settleInput()
        guard let engine = list?.engine, let command = MenuCommand.of(sender) else {
            return
        }
        if command == .exitCodeBlock {
            engine.exitCodeBlock()
        } else if let format = command.formatCommand {
            engine.run(format)
        }
    }

    func runTableCommand(_ sender: UICommand) {
        settleInput()
        guard let command = TableCommand.of(sender) else {
            return
        }
        list?.engine.applyTableCommand(command)
    }

    /// None over a read-only note.
    override var inputAccessoryView: UIView? {
        isEditable ? KeyboardBar.shown(by: self, keyboardBar) : nil
    }

    @objc private func runEditorKey(_ sender: UIKeyCommand) {
        guard let index = sender.propertyList as? Int, Self.commands.indices.contains(index) else {
            return
        }
        var command = Self.commands[index]
        // ⇧Return is a line break within a paragraph or heading, and Return anywhere else.
        if command == .lineBreak, editedBlock?.isInline != true {
            command = .newline
        }
        perform(command)
    }

    /// Forward Delete, by its key code: `UIKeyCommand.inputDelete` is Backspace, which `deleteBackward()` takes, and no
    /// key command matches forward Delete, which UIKit's text input takes first.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let taken = !takesForwardDelete ? [] : presses.filter { press in
            press.key.map { $0.keyCode == .keyboardDeleteForward && $0.modifierFlags.isDisjoint(with: [.command, .control, .alternate]) } == true
        }
        forwardDeletes.formUnion(taken)
        if !taken.isEmpty {
            perform(.deleteForward)
        }
        let rest = presses.subtracting(taken)
        if !rest.isEmpty {
            super.pressesBegan(rest, with: event)
        }
    }

    /// A press taken as it began ends here too, UIKit's own key handling never having seen it start.
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = untakingForwardDeletes(presses)
        if !rest.isEmpty {
            super.pressesEnded(rest, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = untakingForwardDeletes(presses)
        if !rest.isEmpty {
            super.pressesCancelled(rest, with: event)
        }
    }

    /// Whether forward Delete goes to the engine. UIKit's own, which repeats while the key is held, selects forward from
    /// the caret and calls `deleteBackward()`, and stops at a block's end. Never while composing, the input method keeping
    /// its keys.
    var takesForwardDelete: Bool {
        guard let block = editedBlock, let engine = list?.engine else {
            return true
        }
        guard !block.hasMarkedText() else {
            return false
        }
        let selection = block.textSelection
        return selection.length == 0 && engine.modelOffset(selection.location, in: block) >= engine.modelOffset(block.storage.length, in: block)
    }

    /// The engine's `caretMovedByHand()`, but UIKit's forward Delete's selection, and the software keyboard's Backspace's
    /// across a block's start, stay in the typing run, noted for `deleteBackwardCommand()`.
    func caretMovedByHand(to range: UITextRange) {
        forwardDeleteSelection = nil
        backwardDelete = nil
        guard let block = editedBlock, block.textSelection.length == 0 else {
            list?.engine.caretMovedByHand()
            return
        }
        let caret = block.textSelection.location
        if editedLocation(of: Place.of(range.start)) == nil, editedLocation(of: Place.of(range.end)) == caret,
           offset(from: range.start, to: range.end) == 1 {
            backwardDelete = (Place.of(range.end), nil)
            return
        }
        guard let start = editedLocation(of: Place.of(range.start)), let end = editedLocation(of: Place.of(range.end)),
              start == caret, end > caret, end <= block.location(caret, movedBy: .character(forward: true)) else {
            list?.engine.caretMovedByHand()
            return
        }
        forwardDeleteSelection = NSRange(location: caret, length: end - caret)
    }

    /// `.deleteForward` from the caret UIKit's forward Delete started at, in place of deleting what it selected, which
    /// could split an emoji and which undo would select again; `.deleteBackward` from the caret the software keyboard's
    /// Backspace started at, whose selection would join the block to the one before where Backspace does otherwise.
    func deleteBackwardCommand() -> EditorCommand {
        let noted = backwardDelete
        backwardDelete = nil
        if let noted, let selection = noted.selection, holdsSelection, list?.engine.selection == selection {
            list?.engine.placeCaret(at: noted.caret)
            return .deleteBackward
        }
        guard let range = forwardDeleteSelection, let block = editedBlock, block.textSelection == range else {
            return .deleteBackward
        }
        forwardDeleteSelection = nil
        block.placeCaret(atLocation: range.location)
        return .deleteForward
    }

    /// `presses` without those `pressesBegan` took, which it forgets.
    private func untakingForwardDeletes(_ presses: Set<UIPress>) -> Set<UIPress> {
        let taken = forwardDeletes.intersection(presses)
        forwardDeletes.subtract(taken)
        return presses.subtracting(taken)
    }

    /// Takes `command`: the engine first, then the block, as the Mac's `TextBlockView.doCommand(by:)` does.
    func perform(_ command: EditorCommand) {
        settleInput()
        let selected = selectedTextRange
        // ⌥↑/↓ as AppKit binds them: a character, then to the paragraph's edge, so from one they go on to the next's.
        if command == .moveToParagraphStart || command == .moveToParagraphEnd {
            performOne(command == .moveToParagraphEnd ? .moveForward : .moveBackward)
        }
        performOne(command)
        // Not for a key the slash menu took, nor one at the document's edge.
        if command.movesCaret, selectedTextRange != selected {
            voiceOver.post(.caretMoved)
        }
    }

    private func performOne(_ command: EditorCommand) {
        guard let list else {
            return
        }
        let engine = list.engine
        if holdsSelection {
            if engine.blockSelection == nil, engine.selection != nil, engine.moveCaretBelowFrontMatterHeader(for: command) {
                return
            }
            if !engine.performOnSelection(command) {
                if command == .pageUp || command == .pageDown {
                    // As without the selection.
                    list.scrollPage(down: command == .pageDown)
                } else if !engine.isEditable, engine.selection?.isEmpty == true {
                    // A read-only note's empty selection goes with any other key, the keyboard with it (`listSelectionDidChange()`).
                    engine.selection = nil
                }
            }
            return
        }
        guard let block = editedBlock else {
            return
        }
        if command == .cancel, escape(in: block) {
            return
        }
        // As AppKit's, a key that moves or replaces a selection takes its lower end as the next line's start; a Shift-move
        // goes on from where it shows.
        switch command {
        case .extend, .pageUp, .pageDown, .cancel:
            break
        default:
            block.dropStartUpstream()
        }
        if engine.perform(command, in: block) {
            return
        }
        performInBlock(command, block)
    }

    /// Esc: a link's card a click showed goes, or front matter's source shows as its header again. Returns whether it
    /// did either.
    private func escape(in block: TextBlockUIView) -> Bool {
        guard let engine = list?.engine else {
            return false
        }
        if engine.linkCard != nil {
            engine.closeLinkCard()
            return true
        }
        return engine.item(of: block).map(engine.index.leaf(ofItem:)) == 0 && engine.concealFrontMatterSource()
    }

    /// `command` as a text view takes it in its own text.
    private func performInBlock(_ command: EditorCommand, _ block: TextBlockUIView) {
        let selection = block.textSelection
        switch command {
        case .newline, .newlineIgnoringFieldEditor:
            block.insert("\n")
        case .lineBreak:
            block.insertLineBreak()
        case .tab:
            block.insert("\t")
        case .deleteBackward:
            block.deleteBackward()
        case .deleteForward:
            block.deleteForward()
        case .moveLeft, .moveBackward:
            placeCaret(selection.length > 0 ? selection.location : block.location(selection.location, movedBy: .character(forward: false)), in: block)
        case .moveRight, .moveForward:
            let end = NSMaxRange(selection)
            placeCaret(selection.length > 0 ? end : block.location(end, movedBy: .character(forward: true)), in: block)
        case .moveWordLeft:
            placeCaret(block.location(selection.location, movedBy: .word(forward: false)), in: block)
        case .moveWordRight:
            placeCaret(block.location(NSMaxRange(selection), movedBy: .word(forward: true)), in: block)
        case .moveToLineStart:
            placeCaret(lineEdge(from: selection.location, forward: false, in: block).location, in: block)
        case .moveToParagraphStart:
            placeCaret(block.location(selection.location, movedBy: .paragraphEdge(forward: false)), in: block)
        case .moveToLineEnd:
            let edge = lineEdge(from: NSMaxRange(selection), forward: true, in: block)
            placeCaret(edge.location, upstream: edge.upstream, in: block)
        case .moveToParagraphEnd:
            placeCaret(block.location(NSMaxRange(selection), movedBy: .paragraphEdge(forward: true)), in: block)
        case .moveUp, .moveDown:
            let from = command == .moveUp ? selection.location : NSMaxRange(selection)
            let next = moved(from, lineUp: command == .moveUp, in: block)
            placeCaret(next?.location ?? from, upstream: next?.upstream == true, in: block)
        case .extend(let move):
            extend(by: move, in: block)
        default:
            break
        }
    }

    /// Moves the selection's moving end by `move`, its anchor staying unless `SelectionMove.growsPastAnchor`: what the engine
    /// leaves in the block.
    private func extend(by move: SelectionMove, in block: TextBlockUIView) {
        let range = block.textSelection
        let anchor = block.anchorLocation
        let focus = anchor == range.location ? NSMaxRange(range) : range.location
        let (moved, upstream): (Int, Bool) = switch move {
        case .line(let forward):
            self.moved(focus, lineUp: !forward, in: block) ?? (block.location(focus, movedBy: .document(forward: forward)), false)
        case .lineEdge(let forward):
            lineEdge(from: focus, forward: forward, in: block)
        default:
            (block.location(focus, movedBy: move), false)
        }
        let kept = move.anchor(anchor, movingFocus: focus, to: moved)
        let keptIsUpstream = block.selectionEndIsUpstream(at: kept)
        let (lower, upper) = moved < kept ? ((moved, upstream), (kept, keptIsUpstream)) : ((kept, keptIsUpstream), (moved, upstream))
        block.selectText(NSRange(location: lower.0, length: upper.0 - lower.0), upstream: upper.1, startUpstream: lower.1)
        block.selectionAnchor = kept
        block.scrollListToShow(NSRange(location: moved, length: 0))
    }

    /// Where `location` goes a line up or down in `block`, at the column ↑ and ↓ keep, the engine's across blocks.
    private func moved(_ location: Int, lineUp upward: Bool, in block: TextBlockUIView) -> (location: Int, upstream: Bool)? {
        guard let engine = list?.engine else {
            return nil
        }
        let column = engine.stickyX ?? engine.caretX(in: block, at: location)
        engine.stickyX = column
        return block.location(engine.lineLocation(location, in: block), lineUp: upward, atX: block.viewPoint(fromCanvas: CGPoint(x: column, y: 0)).x)
    }

    /// The edge of the line `location` shows on (`lineLocation`): an upstream caret is already at its end going forward, and
    /// the end of a line wrapped within a word is upstream, where its place in the text starts the next line.
    private func lineEdge(from location: Int, forward: Bool, in block: TextBlockUIView) -> (location: Int, upstream: Bool) {
        let line = list?.engine.lineLocation(location, in: block) ?? location
        if forward, line != location {
            return (location, true)
        }
        let edge = block.location(line, movedBy: .lineEdge(forward: forward))
        return (edge, forward && BlockListEngine.lineFragment(startingAt: edge, in: block) != nil)
    }

    private func placeCaret(_ location: Int, upstream: Bool = false, in block: TextBlockUIView) {
        block.selectText(NSRange(location: location, length: 0), upstream: upstream)
        block.scrollListToShow(NSRange(location: location, length: 0))
    }

    /// Each key and the command it gives, ahead of UIKit's own handling of the arrows, Tab, and Esc.
    private static let keys: [EditorKey] = {
        let none: UIKeyModifierFlags = []
        var keys: [EditorKey] = []
        for forward in [false, true] {
            let input = forward ? UIKeyCommand.inputRightArrow : UIKeyCommand.inputLeftArrow
            keys += [
                EditorKey(input, none, forward ? .moveRight : .moveLeft),
                EditorKey(input, .alternate, forward ? .moveWordRight : .moveWordLeft),
                EditorKey(input, .command, forward ? .moveToLineEnd : .moveToLineStart),
                EditorKey(input, .shift, .extend(.character(forward: forward))),
                EditorKey(input, [.shift, .alternate], .extend(.word(forward: forward))),
                EditorKey(input, [.shift, .command], .extend(.lineEdge(forward: forward)))
            ]
        }
        for forward in [false, true] {
            let input = forward ? UIKeyCommand.inputDownArrow : UIKeyCommand.inputUpArrow
            keys += [
                EditorKey(input, none, forward ? .moveDown : .moveUp),
                EditorKey(input, .alternate, forward ? .moveToParagraphEnd : .moveToParagraphStart),
                EditorKey(input, .command, forward ? .moveToDocumentEnd : .moveToDocumentStart),
                EditorKey(input, .shift, .extend(.line(forward: forward))),
                EditorKey(input, [.shift, .alternate], .extend(.paragraph(forward: forward))),
                EditorKey(input, [.shift, .command], .extend(.document(forward: forward)))
            ]
        }
        return keys + [
            EditorKey("\r", .shift, .lineBreak), EditorKey("\r", .alternate, .newlineIgnoringFieldEditor),
            EditorKey("\t", none, .tab), EditorKey("\t", .shift, .backtab),
            EditorKey(UIKeyCommand.inputEscape, none, .cancel), EditorKey("d", .control, .deleteForward),
            EditorKey(UIKeyCommand.inputPageUp, none, .pageUp), EditorKey(UIKeyCommand.inputPageDown, none, .pageDown),
            EditorKey(UIKeyCommand.inputHome, none, .moveToDocumentStart), EditorKey(UIKeyCommand.inputEnd, none, .moveToDocumentEnd)
        ]
    }()

    private static let commands = keys.map(\.command)

    private static let formatKeys = MenuCommand.keyCommands { $0.formatCommand != nil || $0 == .exitCodeBlock }

    private static let editorKeys: [UIKeyCommand] = keys.enumerated().map { index, key in
        let command = UIKeyCommand(
            title: "",
            action: #selector(runEditorKey(_:)),
            input: key.input,
            modifierFlags: key.modifiers,
            propertyList: index
        )
        command.wantsPriorityOverSystemBehavior = true
        return command
    }
}

private struct EditorKey {
    let input: String
    let modifiers: UIKeyModifierFlags
    let command: EditorCommand

    init(_ input: String, _ modifiers: UIKeyModifierFlags, _ command: EditorCommand) {
        self.input = input
        self.modifiers = modifiers
        self.command = command
    }
}
