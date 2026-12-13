import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import UIKit

/// The canvas's text input: the document's keyboard, over the text of the block the caret is in (`editedBlock`), so the
/// keyboard stays up as the caret crosses into another block. Positions are offsets in that block's text, and geometry is
/// in the canvas; keys that cross a block's edges go to `BlockListEngine` first (`perform(_:)`), as on the Mac.
extension BlockListCanvasUIView: UITextInput {
    /// The block the keyboard types into: none while the canvas holds the list's own selection.
    var editedBlock: TextBlockUIView? {
        guard isFirstResponder, !holdsSelection else {
            return nil
        }
        return list?.engine.keyboardBlock?.textBlock
    }

    override var canBecomeFirstResponder: Bool {
        list?.engine.isEditable == true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else {
            return false
        }
        selectionDisplay.isActivated = true
        selectionDisplay.setNeedsSelectionUpdate()
        // A hardware keyboard's focus would stay where it was (the sidebar's list), which takes Return and Tab.
        UIFocusSystem.focusSystem(for: self)?.requestFocusUpdate(to: self)
        NotificationCenter.default.post(name: PlatformWindow.keyboardDidMoveNotification, object: self)
        return true
    }

    /// While it has the keyboard, so the keys a focused item takes (Return, Tab, Space) come here.
    override var canBecomeFocused: Bool {
        isFirstResponder
    }

    /// A composition lands as the keyboard leaves, or no key would reach it again.
    override func resignFirstResponder() -> Bool {
        list?.commitMarkedText()
        guard super.resignFirstResponder() else {
            return false
        }
        selectionDisplay.isActivated = false
        holdsSelection = false
        NotificationCenter.default.post(name: PlatformWindow.keyboardDidMoveNotification, object: self)
        return true
    }

    /// The document's history, not one of UIKit's own: the steps are `EditHistory`'s.
    override var undoManager: UndoManager? {
        list?.controller == nil ? nil : historyUndo
    }

    /// Gives the keyboard to `block`'s text, telling the input system its text is another now.
    func take(_ block: TextBlockUIView) {
        holdsSelection = false
        if !isFirstResponder {
            _ = becomeFirstResponder()
        }
        textDidChangeUnderInput()
    }

    /// Takes the keyboard for the list's own selection.
    func takeSelection() {
        holdsSelection = true
        if !isFirstResponder {
            _ = becomeFirstResponder()
        }
        textDidChangeUnderInput()
    }

    /// The block's selection moved: the caret shows there, and the input system reads it afresh unless it moved it.
    func selectionDidChange() {
        selectionDisplay.setNeedsSelectionUpdate()
        if changedUnderInput == nil {
            inputDelegate?.selectionWillChange(self)
            inputDelegate?.selectionDidChange(self)
        }
    }

    /// Tells the input system the text it reads changed other than through it (another block, the app's commit of a
    /// composition), so it drops what it knew of it.
    func textDidChangeUnderInput() {
        selectionDisplay.setNeedsSelectionUpdate()
        guard changedUnderInput == nil else {
            changedUnderInput = true
            return
        }
        inputDelegate?.textWillChange(self)
        inputDelegate?.textDidChange(self)
    }

    /// Takes away `block`'s composition uncommitted, as the block goes back to the pool.
    func dropComposition(in block: TextBlockUIView) {
        block.dropMarkedText()
        textDidChangeUnderInput()
    }

    /// Runs `body` for the input system, which isn't told of its own changes, only of the others it brings.
    private func takingInput(_ body: () -> Void) {
        changedUnderInput = false
        body()
        let changed = changedUnderInput == true
        changedUnderInput = nil
        if changed {
            textDidChangeUnderInput()
        }
    }

    // MARK: UIKeyInput

    var hasText: Bool {
        (editedBlock?.storage.length ?? 0) > 0
    }

    func insertText(_ text: String) {
        takingInput {
            switch text {
            case "\n", "\r":
                perform(.newline)
            case "\t":
                perform(.tab)
            default:
                type(text)
            }
        }
    }

    func deleteBackward() {
        takingInput {
            if let block = editedBlock, let marked = block.marked {
                let text = (block.storage.string as NSString).substring(with: marked)
                let shorter = String(text.dropLast())
                block.setMarked(shorter, selected: NSRange(location: (shorter as NSString).length, length: 0))
            } else {
                perform(.deleteBackward)
            }
        }
    }

    /// Types `text` at the caret, or over the list's selection, which goes first.
    private func type(_ text: String) {
        guard let list else {
            return
        }
        if holdsSelection {
            guard list.engine.replaceSelection() != nil, let block = editedBlock else {
                return
            }
            block.insert(text)
        } else {
            editedBlock?.insert(text)
        }
    }

    // MARK: Text

    func text(in range: UITextRange) -> String? {
        guard let block = editedBlock, let range = clamped(range) else {
            return nil
        }
        return (block.storage.string as NSString).substring(with: range)
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let block = editedBlock, let range = clamped(range) else {
            return
        }
        takingInput {
            block.replace(range, with: text)
        }
    }

    var selectedTextRange: UITextRange? {
        get {
            editedBlock.map { OffsetRange($0.textSelection) }
        }
        set {
            guard let block = editedBlock, let range = newValue.flatMap(clamped) else {
                return
            }
            list?.engine.caretMovedByHand()
            takingInput {
                block.selectText(range)
            }
        }
    }

    var markedTextRange: UITextRange? {
        editedBlock?.marked.map(OffsetRange.init)
    }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        takingInput {
            if holdsSelection, list?.engine.replaceSelection() == nil {
                return
            }
            editedBlock?.setMarked(markedText ?? "", selected: selectedRange)
        }
    }

    func unmarkText() {
        takingInput {
            editedBlock?.unmark(byApp: false)
        }
    }

    // MARK: Positions

    var beginningOfDocument: UITextPosition {
        Offset(0)
    }

    var endOfDocument: UITextPosition {
        Offset(editedBlock?.storage.length ?? 0)
    }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        let start = Offset.of(fromPosition), end = Offset.of(toPosition)
        return OffsetRange(NSRange(location: min(start, end), length: abs(end - start)))
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        let moved = Offset.of(position) + offset
        return moved >= 0 && moved <= (editedBlock?.storage.length ?? 0) ? Offset(moved) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        guard let block = editedBlock else {
            return nil
        }
        var location = min(Offset.of(position), block.storage.length)
        for _ in 0..<max(offset, 0) {
            switch direction {
            case .left, .right:
                location = block.location(location, movedBy: .character(forward: direction == .right))
            case .up, .down:
                let column = list.map { block.viewPoint(fromCanvas: $0.engine.caretRect(in: block, at: location).origin).x } ?? 0
                guard let next = block.location(location, lineUp: direction == .up, atX: column) else {
                    return nil
                }
                location = next
            @unknown default:
                return nil
            }
        }
        return Offset(location)
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let first = Offset.of(position), second = Offset.of(other)
        return first < second ? .orderedAscending : first > second ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        Offset.of(toPosition) - Offset.of(from)
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        let location = Offset.of(position)
        let end = direction == .left || direction == .up ? 0 : editedBlock?.storage.length ?? location
        return textRange(from: position, to: Offset(end))
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        .natural
    }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // MARK: Geometry

    func firstRect(for range: UITextRange) -> CGRect {
        guard let block = editedBlock, let range = clamped(range) else {
            return .null
        }
        return block.lineParts(of: range).first.map { block.canvasRect(fromView: $0.rect) } ?? caretRect(for: Offset(range.location))
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        guard let block = editedBlock, let list else {
            return .null
        }
        let rect = list.engine.caretRect(in: block, at: min(Offset.of(position), block.storage.length))
        return CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        guard let block = editedBlock, let range = clamped(range), range.length > 0 else {
            return []
        }
        let rects = block.lineRects(of: range).map { SelectionRect(rect: block.canvasRect(fromView: $0)) }
        rects.first?.isStart = true
        rects.last?.isEnd = true
        return rects
    }

    func closestPosition(to point: CGPoint) -> UITextPosition? {
        guard let block = editedBlock else {
            return nil
        }
        return Offset(block.insertionIndex(at: block.viewPoint(fromCanvas: point)))
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        guard let position = closestPosition(to: point) else {
            return nil
        }
        let offset = Offset.of(position)
        return Offset(min(max(offset, Offset.of(range.start)), Offset.of(range.end)))
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        guard let block = editedBlock, let position = closestPosition(to: point), block.storage.length > 0 else {
            return nil
        }
        let location = min(Offset.of(position), block.storage.length - 1)
        return OffsetRange(block.storage.mutableString.rangeOfComposedCharacterSequence(at: location))
    }

    var textInputView: UIView {
        self
    }

    /// `range`'s offsets within the edited block's text.
    private func clamped(_ range: UITextRange) -> NSRange? {
        guard let length = editedBlock?.storage.length else {
            return nil
        }
        let start = min(max(Offset.of(range.start), 0), length)
        let end = min(max(Offset.of(range.end), start), length)
        return NSRange(location: start, length: end - start)
    }
}

extension BlockListCanvasUIView: UITextSelectionDisplayInteractionDelegate {}

/// An offset in the edited block's text.
final class Offset: UITextPosition {
    let offset: Int

    init(_ offset: Int) {
        self.offset = offset
    }

    static func of(_ position: UITextPosition) -> Int {
        (position as? Offset)?.offset ?? 0
    }
}

final class OffsetRange: UITextRange {
    let range: NSRange

    init(_ range: NSRange) {
        self.range = range
    }

    override var start: UITextPosition {
        Offset(range.location)
    }

    override var end: UITextPosition {
        Offset(NSMaxRange(range))
    }

    override var isEmpty: Bool {
        range.length == 0
    }
}

private final class SelectionRect: UITextSelectionRect {
    private let frame: CGRect
    var isStart = false
    var isEnd = false

    init(rect: CGRect) {
        frame = rect
    }

    override var rect: CGRect {
        frame
    }

    override var writingDirection: NSWritingDirection {
        .natural
    }

    override var containsStart: Bool {
        isStart
    }

    override var containsEnd: Bool {
        isEnd
    }

    override var isVertical: Bool {
        false
    }
}

/// The canvas's undo: `EditHistory`'s steps, through the engine, which lands a composition and asks the app first.
final class HistoryUndoManager: UndoManager {
    private weak var canvas: BlockListCanvasUIView?

    init(canvas: BlockListCanvasUIView) {
        self.canvas = canvas
        super.init()
    }

    private var history: UndoManager? {
        canvas?.list?.controller?.undoManager
    }

    override var canUndo: Bool {
        canvas?.list?.engine.isEditable == true && history?.canUndo == true
    }

    override var canRedo: Bool {
        canvas?.list?.engine.isEditable == true && history?.canRedo == true && canvas?.list?.engine.isComposing == false
    }

    override var undoActionName: String {
        history?.undoActionName ?? ""
    }

    override var redoActionName: String {
        history?.redoActionName ?? ""
    }

    override func undo() {
        _ = canvas?.list?.engine.undo()
    }

    override func redo() {
        _ = canvas?.list?.engine.redo()
    }
}
