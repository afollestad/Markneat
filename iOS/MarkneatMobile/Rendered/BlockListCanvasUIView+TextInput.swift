import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import UIKit

/// The canvas's text input: the document's keyboard, over the text of the block the caret is in (`editedBlock`), so the
/// keyboard stays up as the caret crosses into another block. Positions are places in the document (`Place`), counted
/// in the edited block's text within it and as find reads the text across blocks, and geometry is in the canvas; keys
/// that cross a block's edges go to `BlockListEngine` first (`perform(_:)`), as on the Mac.
extension BlockListCanvasUIView: UITextInput {
    /// The block the keyboard types into: none while the canvas holds the list's own selection, or in a read-only note,
    /// whose selections are all the list's, though a block may still hold the caret it had when the note locked.
    var editedBlock: TextBlockUIView? {
        guard isFirstResponder, !holdsSelection, isEditable else {
            return nil
        }
        return list?.engine.keyboardBlock?.textBlock
    }

    /// A read-only note's too, which takes the keyboard to select in, and shows none (`isEditable`). Not refused while
    /// nothing's selected: the text interaction takes the keyboard before it sets the range.
    override var canBecomeFirstResponder: Bool {
        list != nil
    }

    var isEditable: Bool {
        list?.engine.isEditable == true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else {
            return false
        }
        // The list's selection outlasts the keyboard, as a text view's does, and is what the keys act on again.
        if let engine = list?.engine, engine.selection != nil || engine.blockSelection != nil {
            holdsSelection = true
        }
        // The text interaction shows its caret only for the keyboard its own touches gave; the list's tap gives it too.
        followSelectionDisplay()
        // A hardware keyboard's focus would stay where it was (the sidebar's list), which takes Return and Tab.
        UIFocusSystem.focusSystem(for: self)?.requestFocusUpdate(to: self)
        NotificationCenter.default.post(name: PlatformWindow.keyboardDidMoveNotification, object: self)
        list?.refreshHandle()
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
        holdsSelection = false
        followSelectionDisplay()
        NotificationCenter.default.post(name: PlatformWindow.keyboardDidMoveNotification, object: self)
        list?.refreshHandle()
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
        followSelectionDisplay()
        textDidChangeUnderInput()
    }

    /// Takes the keyboard for the list's own selection.
    func takeSelection() {
        guard !holdsNothing else {
            return
        }
        holdsSelection = true
        if !isFirstResponder {
            _ = becomeFirstResponder()
        }
        followSelectionDisplay()
        textDidChangeUnderInput()
    }

    /// Whether a read-only note has nothing selected to copy: its canvas takes no keyboard then, whose keys would take
    /// the scroll view's, and gives it up once the selection's gone.
    var holdsNothing: Bool {
        guard let engine = list?.engine, !engine.isEditable else {
            return false
        }
        return engine.blockSelection == nil && engine.selection?.isEmpty != false
    }

    /// The block's selection moved: the caret shows there, and the input system reads it afresh unless it moved it.
    func selectionDidChange() {
        selectionDisplay?.setNeedsSelectionUpdate()
        if changedUnderInput == nil {
            inputDelegate?.selectionWillChange(self)
            inputDelegate?.selectionDidChange(self)
        }
    }

    /// Tells the input system the text it reads changed other than through it (another block, the app's commit of a
    /// composition), so it drops what it knew of it.
    func textDidChangeUnderInput() {
        selectionDisplay?.setNeedsSelectionUpdate()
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
        if let block = editedBlock, let range = local(range) {
            return (block.storage.string as NSString).substring(with: range)
        }
        guard let text = documentText else {
            return nil
        }
        let start = offset(of: Place.of(range.start), in: text), end = offset(of: Place.of(range.end), in: text)
        return text.string(in: start..<max(start, end))
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let block = editedBlock, let range = local(range) else {
            return
        }
        takingInput {
            block.replace(range, with: text)
        }
    }

    /// The edited block's selection, or the list's across blocks; none for blocks selected whole.
    var selectedTextRange: UITextRange? {
        get {
            if holdsSelection {
                // An empty one draws no caret, as on the Mac, where one would run down a block that takes none.
                return list?.engine.selection.flatMap { $0.isEmpty ? nil : PlaceRange($0.start, $0.end) }
            }
            return editedBlock.flatMap { block in editedLeaf.map { PlaceRange(in: $0, block.textSelection) } }
        }
        set {
            guard let list else {
                return
            }
            // A read-only note's tap away from its selection, which leaves no caret.
            guard let newValue else {
                if holdsSelection {
                    list.engine.selection = nil
                    list.engine.blockSelection = nil
                }
                // Also where nothing was selected (a double-tap that found no word, after taking the keyboard).
                if isFirstResponder, holdsNothing {
                    _ = resignFirstResponder()
                }
                return
            }
            list.engine.caretMovedByHand()
            takingInput {
                if let block = editedBlock, let range = local(newValue) {
                    block.selectText(range)
                } else {
                    // A composition lands before the keyboard leaves its block.
                    list.commitMarkedText()
                    list.engine.select(anchor: Place.of(newValue.start), focus: Place.of(newValue.end))
                }
            }
        }
    }

    var markedTextRange: UITextRange? {
        guard let block = editedBlock, let leaf = editedLeaf else {
            return nil
        }
        return block.marked.map { PlaceRange(in: leaf, $0) }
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
        Place(DocumentPosition(index: 0, offset: 0))
    }

    var endOfDocument: UITextPosition {
        guard let engine = list?.engine, let last = engine.document.map({ $0.leaves.count - 1 }), last >= 0 else {
            return beginningOfDocument
        }
        return Place(DocumentPosition(index: last, offset: engine.shownLength(ofLeaf: last)))
    }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        let start = Place.of(fromPosition), end = Place.of(toPosition)
        return PlaceRange(min(start, end), max(start, end))
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        let place = Place.of(position)
        if let block = editedBlock, place.index == editedLeaf {
            let moved = place.offset + offset
            if moved >= 0, moved <= block.storage.length {
                return Place(DocumentPosition(index: place.index, offset: moved))
            }
        }
        guard let text = documentText, let engine = list?.engine else {
            return nil
        }
        let moved = self.offset(of: place, in: text) + offset
        guard moved >= 0, moved < text.length, let found = text.position(at: moved) else {
            return nil
        }
        return Place(engine.shownPosition(ofModel: found))
    }

    /// Left and right a character at a time, up and down a line, in the edited block; elsewhere, a character either way.
    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        let place = Place.of(position)
        guard let block = editedBlock, place.index == editedLeaf else {
            let step = direction == .left || direction == .up ? -1 : 1
            return self.position(from: position, offset: step * offset)
        }
        var location = min(place.offset, block.storage.length)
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
        return Place(DocumentPosition(index: place.index, offset: location))
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let first = Place.of(position), second = Place.of(other)
        return first < second ? .orderedAscending : first > second ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        let start = Place.of(from), end = Place.of(toPosition)
        if start.index == end.index {
            return end.offset - start.offset
        }
        guard let text = documentText else {
            return 0
        }
        return offset(of: end, in: text) - offset(of: start, in: text)
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    /// To the edge of the position's block.
    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        let place = Place.of(position)
        let edge = direction == .left || direction == .up ? 0 : length(ofLeaf: place.index)
        return textRange(from: position, to: Place(DocumentPosition(index: place.index, offset: edge)))
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        .natural
    }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // MARK: Geometry

    func firstRect(for range: UITextRange) -> CGRect {
        guard let block = editedBlock, let local = local(range) else {
            return selectionRects(for: range).first?.rect ?? caretRect(for: range.start)
        }
        return block.lineParts(of: local).first.map { block.canvasRect(fromView: $0.rect) } ?? caretRect(for: range.start)
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        let place = Place.of(position)
        guard let list, let document = list.engine.document, place.index < document.leaves.count else {
            return .null
        }
        if let block = editedBlock, place.index == editedLeaf {
            let rect = list.engine.caretRect(in: block, at: min(place.offset, block.storage.length))
            return CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height)
        }
        let line = list.engine.caretLine(at: place, isEnd: false, list.engine.columnGeometry())
        return CGRect(x: line.caretX, y: line.top, width: 2, height: line.bottom - line.top)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        let start = Place.of(range.start), end = Place.of(range.end)
        guard start < end, let list, let document = list.engine.document, end.index < document.leaves.count else {
            return []
        }
        let rects: [SelectionRect]
        if let block = editedBlock, let local = local(range) {
            rects = block.lineRects(of: local).map { SelectionRect(rect: block.canvasRect(fromView: $0)) }
        } else {
            rects = list.engine.highlightRects(from: start, to: end).map(SelectionRect.init)
        }
        rects.first?.isStart = true
        rects.last?.isEnd = true
        return rects
    }

    func closestPosition(to point: CGPoint) -> UITextPosition? {
        list?.engine.position(at: point).map(Place.init)
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        guard let found = closestPosition(to: point).map(Place.of) else {
            return nil
        }
        return Place(min(max(found, Place.of(range.start)), Place.of(range.end)))
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        guard let place = closestPosition(to: point).map(Place.of), let block = editedBlock, place.index == editedLeaf,
              block.storage.length > 0 else {
            return nil
        }
        let location = min(place.offset, block.storage.length - 1)
        return PlaceRange(in: place.index, block.storage.mutableString.rangeOfComposedCharacterSequence(at: location))
    }

    var textInputView: UIView {
        self
    }

    /// The leaf of the block the keyboard types into.
    private var editedLeaf: Int? {
        guard let block = editedBlock, let engine = list?.engine, let item = engine.item(of: block) else {
            return nil
        }
        return engine.index.leaf(ofItem: item)
    }

    /// `range` as offsets in the edited block's text, when it's in that block.
    private func local(_ range: UITextRange) -> NSRange? {
        let start = Place.of(range.start), end = Place.of(range.end)
        guard let length = editedBlock?.storage.length, let leaf = editedLeaf, start.index == leaf, end.index == leaf else {
            return nil
        }
        let from = min(max(start.offset, 0), length)
        let upTo = min(max(end.offset, from), length)
        return NSRange(location: from, length: upTo - from)
    }

    /// The document's text across blocks, as find reads it, for ranges outside the edited block's.
    private var documentText: DocumentText? {
        list.flatMap { list in list.engine.document.map { DocumentText($0, cache: list.engine.selectionTextCache) } }
    }

    /// `place`, an offset in what its block shows, in `text`.
    private func offset(of place: DocumentPosition, in text: DocumentText) -> Int {
        guard let engine = list?.engine, place.index < text.document.leaves.count else {
            return text.length
        }
        let model = engine.modelPosition(ofShown: place)
        return text.start(ofLeaf: model.index) + min(max(model.offset, 0), text.document.leaves[model.index].summary.displayLength)
    }

    func length(ofLeaf leaf: Int) -> Int {
        if let block = editedBlock, leaf == editedLeaf {
            return block.storage.length
        }
        return list?.engine.shownLength(ofLeaf: leaf) ?? 0
    }
}

extension BlockListCanvasUIView: UITextInteractionDelegate {
    /// Touches on text that takes the caret; the list's own tap takes the rest (`BlockListUIView.tapIsTheLists(at:)`).
    func interactionShouldBegin(_ interaction: UITextInteraction, at point: CGPoint) -> Bool {
        list?.tapIsTheLists(at: point) == false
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
