import Foundation

/// Replacing text around parts that must stay as they are: what Writing Tools does to a context holding code, a table,
/// or an inline image, which it was told to leave alone (`NSWritingToolsCoordinator.Context`'s excluded text).
extension MarkdownDocument {
    /// Replaces `range` of the document's text (`DocumentText`'s offsets) with `string`, leaving each of `kept` (runs of
    /// that text: a leaf without inline text and the breaks around it, or an image inside a paragraph) as it is.
    ///
    /// Each kept run inside `range` must appear in `string`, in order; the text between two of them replaces the text
    /// between them, each piece as `replaceText(from:to:with:)` puts it in, so the text comes out exactly as `string`
    /// lays it out. Returns whether it went in; where it can't (a kept run missing from `string` or cut by `range`'s
    /// edge, or a piece reaching into a leaf without inline text), the document is left as it was.
    public mutating func replaceText(in range: Range<Int>, with string: String, keeping kept: [Range<Int>]) -> Bool {
        let text = DocumentText(self)
        guard range.lowerBound >= 0, range.upperBound <= text.length else {
            return false
        }
        let original = Array(text.string(in: range).utf16)
        let replacement = Array(string.utf16)
        // Each piece between kept runs, as a range of the original and what replaces it.
        var pieces: [(original: Range<Int>, replacement: ArraySlice<UInt16>)] = []
        var cursor = 0
        var searchFrom = 0
        // An insertion inside a kept run would change it as surely as a replacement across its edge.
        guard !kept.contains(where: { $0.lowerBound < range.lowerBound && range.lowerBound < $0.upperBound }) else {
            return false
        }
        for run in kept.sorted(by: { $0.lowerBound < $1.lowerBound }) where run.overlaps(range) {
            guard range.lowerBound <= run.lowerBound, run.upperBound <= range.upperBound else {
                return false
            }
            let local = (run.lowerBound - range.lowerBound)..<(run.upperBound - range.lowerBound)
            guard let found = Self.firstRange(of: original[local], in: replacement, from: searchFrom) else {
                return false
            }
            pieces.append((cursor..<local.lowerBound, replacement[searchFrom..<found.lowerBound]))
            cursor = local.upperBound
            searchFrom = found.upperBound
        }
        pieces.append((cursor..<original.count, replacement[searchFrom...]))
        var edited = self
        // The definitions read once, past every piece.
        let replaced = edited.readingDefinitionsOnce { edited in
            // From the last, so each piece's offsets are still the original's.
            for piece in pieces.reversed() where !(piece.original.isEmpty && piece.replacement.isEmpty) {
                guard let start = text.position(at: range.lowerBound + piece.original.lowerBound),
                      let end = text.position(at: range.lowerBound + piece.original.upperBound),
                      edited.replaceText(from: start, to: end, with: String(decoding: piece.replacement, as: UTF16.self)) != nil else {
                    return false
                }
            }
            return true
        }
        guard replaced else {
            return false
        }
        self = edited
        return true
    }

    private static func firstRange(of needle: ArraySlice<UInt16>, in haystack: [UInt16], from start: Int) -> Range<Int>? {
        var index = start
        while index + needle.count <= haystack.count {
            if haystack[index..<(index + needle.count)].elementsEqual(needle) {
                return index..<(index + needle.count)
            }
            index += 1
        }
        return nil
    }
}
