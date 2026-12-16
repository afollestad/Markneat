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
