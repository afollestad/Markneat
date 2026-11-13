import Foundation

/// A document's display text as one string, as find searches it: each leaf's `PlainTextProjection` followed by a line
/// break, so no match runs from one block into the next.
///
/// Offsets come from the leaves' summaries through the B-tree, so mapping one costs O(log n) and nothing is joined up
/// front. A snapshot of a document is a value, so this reads it safely off the main actor.
public struct DocumentText: Sendable {
    public let document: MarkdownDocument

    public init(_ document: MarkdownDocument) {
        self.document = document
    }

    /// The whole string's length in UTF-16 units: every leaf's text and the break after it.
    public var length: Int {
        document.leaves.summary.displayLength + document.leaves.count
    }

    /// Where leaf `index`'s text starts.
    public func start(ofLeaf index: Int) -> Int {
        document.leaves.prefixSummary(upTo: index).displayLength + index
    }

    /// The leaf whose text, or the break after it, holds `offset`, and where that text starts; `nil` past the end.
    public func leaf(containing offset: Int) -> (index: Int, start: Int)? {
        guard offset >= 0 else {
            return nil
        }
        let found = document.leaves.firstIndex { total, count in total.displayLength + count > offset }
        return found.map { ($0.index, $0.prefix.displayLength + $0.index) }
    }

    /// Leaf `index`'s text, exactly as long as its summary says, so the offsets of every leaf after it hold. (A leaf
    /// the parser measured differently from how it now reads would otherwise shift every match after it.)
    public func text(ofLeaf index: Int) -> String {
        let text = PlainTextProjection.text(of: document.content(at: index))
        let units = Array(text.utf16)
        let length = document.leaves[index].summary.displayLength
        if units.count == length {
            return text
        }
        if units.count > length {
            return String(decoding: units[..<length], as: UTF16.self)
        }
        return text + String(repeating: " ", count: length - units.count)
    }

    /// `offset` as a place in a leaf; the break after a leaf's text is its end.
    public func position(at offset: Int) -> DocumentPosition? {
        guard let (index, start) = leaf(containing: offset) else {
            return nil
        }
        return DocumentPosition(index: index, offset: min(offset - start, document.leaves[index].summary.displayLength))
    }

    public func offset(of position: DocumentPosition) -> Int {
        start(ofLeaf: position.index) + position.offset
    }
}
