import MarkneatEditorCore
import MarkneatKit
import UIKit

/// The system's tokenizer over one block's text. Over the whole canvas it reads the document for every query and takes
/// the break between blocks into a word's tail; clamping its answers to the block leaves an empty forward line at a
/// block's end, which UIKit's underline of an accepted correction walks forever.
final class BlockTokenizer: NSObject, UITextInputTokenizer {
    private weak var canvas: BlockListCanvasUIView?

    init(canvas: BlockListCanvasUIView) {
        self.canvas = canvas
    }

    func rangeEnclosingPosition(
        _ position: UITextPosition, with granularity: UITextGranularity, inDirection direction: UITextDirection
    ) -> UITextRange? {
        guard let block = block(at: position) else {
            return nil
        }
        return block.tokenizer.rangeEnclosingPosition(block.local(position), with: granularity, inDirection: direction)
            .map(block.places(of:))
    }

    func position(
        from position: UITextPosition, toBoundary granularity: UITextGranularity, inDirection direction: UITextDirection
    ) -> UITextPosition? {
        guard let block = block(at: position) else {
            return nil
        }
        return block.tokenizer.position(from: block.local(position), toBoundary: granularity, inDirection: direction)
            .map(block.place(of:))
    }

    func isPosition(
        _ position: UITextPosition, atBoundary granularity: UITextGranularity, inDirection direction: UITextDirection
    ) -> Bool {
        guard let block = block(at: position) else {
            return false
        }
        let local = block.local(position)
        // The system's tokenizer ends a line after its break, so a tap past a line's end, before the break, would snap
        // to the next line's first word.
        if granularity == .line, direction == .storage(.forward), block.text.breaksLine(at: Offset.of(local)) {
            return true
        }
        return block.tokenizer.isPosition(local, atBoundary: granularity, inDirection: direction)
    }

    func isPosition(
        _ position: UITextPosition, withinTextUnit granularity: UITextGranularity, inDirection direction: UITextDirection
    ) -> Bool {
        guard let block = block(at: position) else {
            return false
        }
        return block.tokenizer.isPosition(block.local(position), withinTextUnit: granularity, inDirection: direction)
    }

    /// The edited block's own text where `position` is in it (a segment's, a composition included), else its leaf's
    /// `documentText`, counted in model offsets rather than shown ones (`modelPosition(ofShown:)`).
    private func block(at position: UITextPosition) -> Block? {
        let place = Place.of(position)
        guard let canvas, let engine = canvas.list?.engine else {
            return nil
        }
        if let block = canvas.editedBlock, canvas.editedLocation(of: place) != nil {
            let base = engine.segmentBase(of: block)
            return Block(text: BlockText(block.storage.string as NSString, breaks: TypedText.lineBreaks)) {
                $0.offset - base
            } place: {
                DocumentPosition(index: place.index, offset: base + $0)
            }
        }
        guard let text = canvas.documentText, place.index < text.document.leaves.count else {
            return nil
        }
        let start = text.start(ofLeaf: place.index)
        let leaf = text.document.leaves[place.index]
        let string = text.string(in: start..<start + leaf.summary.displayLength)
        // A row's cells end there in a separator, not the break that ends each in its view.
        let breaks = BlockListEngine.isTableRow(leaf.kind)
            ? TypedText.lineBreaks.union(CharacterSet(charactersIn: PlainTextProjection.cellSeparator))
            : TypedText.lineBreaks
        return Block(text: BlockText(string as NSString, breaks: breaks)) {
            engine.modelPosition(ofShown: $0).offset
        } place: {
            engine.shownPosition(ofModel: DocumentPosition(index: place.index, offset: $0))
        }
    }
}

private struct Block {
    let text: BlockText
    let tokenizer: UITextInputStringTokenizer
    private let toLocal: (DocumentPosition) -> Int
    private let toPlace: (Int) -> DocumentPosition

    init(text: BlockText, offset: @escaping (DocumentPosition) -> Int, place: @escaping (Int) -> DocumentPosition) {
        self.text = text
        tokenizer = UITextInputStringTokenizer(textInput: text)
        toLocal = offset
        toPlace = place
    }

    func local(_ position: UITextPosition) -> UITextPosition {
        Offset(min(max(toLocal(Place.of(position)), 0), text.length))
    }

    func place(of position: UITextPosition) -> UITextPosition {
        Place(toPlace(Offset.of(position)))
    }

    func places(of range: UITextRange) -> UITextRange {
        PlaceRange(toPlace(Offset.of(range.start)), toPlace(Offset.of(range.end)))
    }
}

/// Just enough of a text input for the system's tokenizer to read one string: no layout, selection, or editing.
private final class BlockText: UIResponder, UITextInput {
    private let string: NSString
    private let breaks: CharacterSet

    init(_ string: NSString, breaks: CharacterSet) {
        self.string = string
        self.breaks = breaks
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var length: Int {
        string.length
    }

    /// Whether one of `breaks` is at `offset`.
    func breaksLine(at offset: Int) -> Bool {
        offset < length && Unicode.Scalar(string.character(at: offset)).map(breaks.contains) == true
    }

    // MARK: Text and positions

    func text(in range: UITextRange) -> String? {
        let start = Offset.of(range.start), end = Offset.of(range.end)
        return string.substring(with: NSRange(location: start, length: max(end, start) - start))
    }

    var beginningOfDocument: UITextPosition {
        Offset(0)
    }

    var endOfDocument: UITextPosition {
        Offset(length)
    }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        let start = Offset.of(fromPosition), end = Offset.of(toPosition)
        return OffsetRange(min(start, end), max(start, end))
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        let moved = Offset.of(position) + offset
        return moved >= 0 && moved <= length ? Offset(moved) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        self.position(from: position, offset: direction == .left || direction == .up ? -offset : offset)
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
        textRange(from: position, to: direction == .left || direction == .up ? beginningOfDocument : endOfDocument)
    }

    var tokenizer: any UITextInputTokenizer {
        UITextInputStringTokenizer(textInput: self)
    }

    // MARK: Inert

    var hasText: Bool {
        length > 0
    }

    func insertText(_ text: String) {}

    func deleteBackward() {}

    func replace(_ range: UITextRange, withText text: String) {}

    var selectedTextRange: UITextRange?
    var markedTextRange: UITextRange? {
        nil
    }
    var markedTextStyle: [NSAttributedString.Key: Any]?
    weak var inputDelegate: (any UITextInputDelegate)?

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {}

    func unmarkText() {}

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        .natural
    }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    func firstRect(for range: UITextRange) -> CGRect {
        .null
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        .null
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        []
    }

    func closestPosition(to point: CGPoint) -> UITextPosition? {
        nil
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        nil
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        nil
    }
}

private final class Offset: UITextPosition {
    let value: Int

    init(_ value: Int) {
        self.value = value
    }

    static func of(_ position: UITextPosition) -> Int {
        (position as? Offset)?.value ?? 0
    }
}

private final class OffsetRange: UITextRange {
    private let lower: Int
    private let upper: Int

    init(_ lower: Int, _ upper: Int) {
        self.lower = lower
        self.upper = upper
    }

    override var start: UITextPosition {
        Offset(lower)
    }

    override var end: UITextPosition {
        Offset(upper)
    }

    override var isEmpty: Bool {
        lower == upper
    }
}
