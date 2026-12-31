import MarkneatKit
import UIKit

/// A place in the document: a leaf, and an offset in what its block shows; `isUpstream` for a caret shown at the end of
/// a wrapped line rather than the next line's start, the same place in the text.
final class Place: UITextPosition {
    let position: DocumentPosition
    let isUpstream: Bool

    init(_ position: DocumentPosition, upstream: Bool = false) {
        self.position = position
        isUpstream = upstream
    }

    static func of(_ position: UITextPosition) -> DocumentPosition {
        (position as? Place)?.position ?? DocumentPosition(index: 0, offset: 0)
    }

    static func isUpstream(_ position: UITextPosition) -> Bool {
        (position as? Place)?.isUpstream == true
    }
}

final class PlaceRange: UITextRange {
    let lower: DocumentPosition
    let upper: DocumentPosition
    /// A caret's (`Place.isUpstream`); a range's ends are never upstream.
    let isUpstream: Bool

    init(_ lower: DocumentPosition, _ upper: DocumentPosition, upstream: Bool = false) {
        self.lower = lower
        self.upper = upper
        isUpstream = upstream && lower == upper
    }

    convenience init(in leaf: Int, _ range: NSRange, upstream: Bool = false) {
        self.init(
            DocumentPosition(index: leaf, offset: range.location), DocumentPosition(index: leaf, offset: NSMaxRange(range)), upstream: upstream
        )
    }

    /// UIKit shows the edit menu for a tap on the caret only if the ranges it reads before and after are equal.
    nonisolated override func isEqual(_ object: Any?) -> Bool {
        (object as? PlaceRange).map { $0.lower == lower && $0.upper == upper && $0.isUpstream == isUpstream } ?? false
    }

    nonisolated override var hash: Int {
        lower.offset
    }

    override var start: UITextPosition {
        Place(lower, upstream: isUpstream)
    }

    override var end: UITextPosition {
        Place(upper, upstream: isUpstream)
    }

    override var isEmpty: Bool {
        lower == upper
    }
}
