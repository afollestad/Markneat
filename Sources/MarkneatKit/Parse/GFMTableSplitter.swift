import Foundation

/// Splits a GFM table row into cells the way cmark-gfm does: on every `|` not written as `\|` (the only escape its
/// cell scanner knows), code spans included, after dropping one leading and one trailing pipe.
enum GFMTableSplitter {
    /// Each cell's byte range within `row`, trimmed of surrounding whitespace.
    static func cells(in row: [UInt8]) -> [Range<Int>] {
        var start = 0
        var end = row.count
        while start < end, isSpace(row[start]) {
            start += 1
        }
        while end > start, isSpace(row[end - 1]) {
            end -= 1
        }
        if start < end, row[start] == UInt8(ascii: "|") {
            start += 1
        }
        if end > start, row[end - 1] == UInt8(ascii: "|"), !(end - 2 >= start && row[end - 2] == UInt8(ascii: "\\")) {
            end -= 1
        }
        var cells: [Range<Int>] = []
        var cellStart = start
        var position = start
        while position < end {
            if row[position] == UInt8(ascii: "\\"), position + 1 < end, row[position + 1] == UInt8(ascii: "|") {
                position += 2
                continue
            }
            if row[position] == UInt8(ascii: "|") {
                cells.append(trimmed(cellStart..<position, in: row))
                cellStart = position + 1
            }
            position += 1
        }
        cells.append(trimmed(cellStart..<min(end, row.count), in: row))
        return cells
    }

    private static func trimmed(_ range: Range<Int>, in row: [UInt8]) -> Range<Int> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, isSpace(row[lower]) {
            lower += 1
        }
        while upper > lower, isSpace(row[upper - 1]) {
            upper -= 1
        }
        return lower..<upper
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9
    }
}
