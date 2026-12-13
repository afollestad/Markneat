import MarkneatKit
import UIKit

/// A place in the document: a leaf, and an offset in what its block shows.
final class Place: UITextPosition {
    let position: DocumentPosition

    init(_ position: DocumentPosition) {
        self.position = position
    }

    static func of(_ position: UITextPosition) -> DocumentPosition {
        (position as? Place)?.position ?? DocumentPosition(index: 0, offset: 0)
    }
}

final class PlaceRange: UITextRange {
    let lower: DocumentPosition
    let upper: DocumentPosition

    init(_ lower: DocumentPosition, _ upper: DocumentPosition) {
        self.lower = lower
        self.upper = upper
    }

    convenience init(in leaf: Int, _ range: NSRange) {
        self.init(DocumentPosition(index: leaf, offset: range.location), DocumentPosition(index: leaf, offset: NSMaxRange(range)))
    }

    override var start: UITextPosition {
        Place(lower)
    }

    override var end: UITextPosition {
        Place(upper)
    }

    override var isEmpty: Bool {
        lower == upper
    }
}

/// The system's tokenizer, kept within one block: it reads the break between blocks as part of a word's tail, so a tap at
/// a paragraph's end would put the caret at the start of the next.
final class BlockTokenizer: UITextInputStringTokenizer {
    private weak var canvas: BlockListCanvasUIView?

    init(canvas: BlockListCanvasUIView) {
        self.canvas = canvas
        super.init(textInput: canvas)
    }

    override func position(
        from position: UITextPosition, toBoundary granularity: UITextGranularity, inDirection direction: UITextDirection
    ) -> UITextPosition? {
        super.position(from: position, toBoundary: granularity, inDirection: direction).map { inBlock($0, of: Place.of(position)) }
    }

    override func rangeEnclosingPosition(
        _ position: UITextPosition, with granularity: UITextGranularity, inDirection direction: UITextDirection
    ) -> UITextRange? {
        let place = Place.of(position)
        return super.rangeEnclosingPosition(position, with: granularity, inDirection: direction).map {
            PlaceRange(Place.of(inBlock($0.start, of: place)), Place.of(inBlock($0.end, of: place)))
        }
    }

    /// `found`, or the edge of `place`'s block it went past.
    private func inBlock(_ found: UITextPosition, of place: DocumentPosition) -> UITextPosition {
        let position = Place.of(found)
        if position.index < place.index {
            return Place(DocumentPosition(index: place.index, offset: 0))
        }
        if position.index > place.index {
            return Place(DocumentPosition(index: place.index, offset: canvas?.length(ofLeaf: place.index) ?? place.offset))
        }
        return found
    }
}
