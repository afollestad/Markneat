import Foundation

extension String {
    /// This text with each of `edits`, ranges of its UTF-16 units in order and none overlapping, replaced: spliced, the
    /// text copied once, as a keystroke in a 10 MB block can afford. A range splitting a surrogate pair goes through
    /// UTF-16, which leaves a replacement character for the half kept.
    func replacingUTF16(_ edits: some Sequence<(range: Range<Int>, string: String)>) -> String {
        var pieces: [Piece] = []
        var start = utf16.startIndex
        var offset = 0
        for edit in edits {
            let lower = utf16.index(start, offsetBy: edit.range.lowerBound - offset)
            let upper = utf16.index(lower, offsetBy: edit.range.count)
            guard lower.samePosition(in: unicodeScalars) != nil, upper.samePosition(in: unicodeScalars) != nil else {
                var units = Array(utf16)
                for edit in Array(edits).reversed() {
                    units.replaceSubrange(edit.range, with: Array(edit.string.utf16))
                }
                return String(decoding: units, as: UTF16.self)
            }
            pieces.append(Piece(lower: lower, upper: upper, string: edit.string))
            (start, offset) = (upper, edit.range.upperBound)
        }
        var result = ""
        result.reserveCapacity(utf8.count + pieces.reduce(0) { $0 + $1.string.utf8.count })
        var kept = startIndex
        for piece in pieces {
            result += self[kept..<piece.lower]
            result += piece.string
            kept = piece.upper
        }
        result += self[kept...]
        return result
    }

    private struct Piece {
        let lower: Index
        let upper: Index
        let string: String
    }

    /// The UTF-16 units of `range` of this text.
    func utf16Units(in range: Range<Int>) -> [UInt16] {
        let lower = utf16.index(utf16.startIndex, offsetBy: range.lowerBound)
        return Array(utf16[lower..<utf16.index(lower, offsetBy: range.count)])
    }
}

extension Array {
    /// This array less the elements at `offsets`, which are in increasing order, moved down once each.
    mutating func removeAll(atSortedOffsets offsets: [Int]) {
        guard let first = offsets.first else {
            return
        }
        var kept = first
        var next = 0
        for index in first..<count {
            if next < offsets.count, offsets[next] == index {
                next += 1
                continue
            }
            swapAt(kept, index)
            kept += 1
        }
        removeLast(count - kept)
    }
}
