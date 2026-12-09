import Foundation

/// Quote, line by line, taking a list item's lines with it.
extension SourceCommands {
    static func isQuoted(_ line: SourceLine) -> Bool {
        if case .fencedCode(let open) = line.state {
            return open.quoteDepth > 0
        }
        return !line.prefixes.quotes.isEmpty
    }

    static func quote(over selection: Range<Int>, in lines: SourceLines, into builder: inout SourceEditBuilder) -> Bool {
        // A fence the selection starts or ends in is quoted whole, or its lines would leave it.
        var start = lines.line(at: selection.lowerBound)
        var last = lines.lastLine(of: selection)
        if start.kind == .code, let fence = fence(holding: start, in: lines) {
            start = fence.opener
        }
        if last.kind == .code, let closer = fence(holding: last, in: lines)?.closer {
            last = closer
        }
        var quoted: [SourceLine] = []
        lines.forEachLine(covering: start.start..<last.contentEnd) { line in
            if line.kind != .frontMatter {
                quoted.append(line)
            }
        }
        // An item's lines go with it, or they'd be left out of it.
        quoted += linesUnderItems(endingIn: quoted, in: lines)
        let filled = quoted.filter { !$0.isBlank || isQuoted($0) }
        guard !filled.isEmpty else {
            if selection.isEmpty, let line = quoted.first {
                // A blank line between an item's paragraphs takes its quote in the item.
                let column = line.prefixes.quotes.isEmpty ? blankQuoteColumn(line, in: lines) : 0
                let spaces = SourceLinePrefixes.spacesEnd(line.units, from: 0)
                builder.insert(String(repeating: " ", count: column - min(column, spaces)) + "> ", at: line.start + min(column, spaces))
                return true
            }
            return false
        }
        if filled.allSatisfy(isQuoted) {
            for line in quoted {
                if let marker = quoteMarker(of: line) {
                    builder.delete((line.start + marker.lowerBound)..<(line.start + marker.upperBound))
                }
            }
            return true
        }
        // A quote's `>` before a task item would make its box text.
        guard !quoted.contains(where: { $0.kind == .prose && $0.prefixes.markers.contains { $0.box != nil } }) else {
            return false
        }
        let column = quoteColumn(filled[0], in: lines)
        for line in quoted {
            insertQuote(on: line, atColumn: column, into: &builder)
        }
        return true
    }

    /// Where a quote starting at `line` goes: a nested item's at its marker, inside the item it's in; text or a fence
    /// indented under an item at that item's text column (at the top level, four spaces would make the quote code).
    private static func quoteColumn(_ line: SourceLine, in lines: SourceLines) -> Int {
        guard line.kind != .frontMatter else {
            return 0
        }
        if line.kind == .prose, let marker = line.prefixes.markers.first {
            return marker.column
        }
        // Only an item left of a paragraph that starts left of the text can hold the text.
        var limit = indentation(of: line)
        let depth = line.prefixes.quotes.count
        var current = line
        for _ in 0..<listScanLimit where limit > 0 {
            guard let previous = lines.previous(before: current), previous.kind != .frontMatter else {
                return 0
            }
            current = previous
            let quotes = previous.prefixes.quotes
            guard previous.kind == .prose, !previous.isBlank, quotes.count >= depth else {
                continue
            }
            // Only markers before a deeper quote are in this one: an item can start with a quote.
            let base = depth > 0 ? quotes[depth - 1].upperBound : 0
            let markers = previous.prefixes.markers.filter { $0.base == base }
            // A tab counts one here, so text a tab in is in an item whose text starts two in: it goes at the tab.
            if let holder = markers.last(where: { $0.column < limit }) {
                return min(holder.contentColumn, limit)
            }
            if markers.isEmpty, quotes.count > depth {
                limit = min(limit, quotes[depth].lowerBound - base)
            } else if markers.isEmpty, !continues(previous, in: lines) {
                limit = min(limit, indentation(of: previous))
            }
        }
        return 0
    }

    /// The column a quote on the blank `line` goes at: in the item the text below it is in, or between two items, in
    /// the one above, so the list goes on past it.
    private static func blankQuoteColumn(_ line: SourceLine, in lines: SourceLines) -> Int {
        guard let below = nonBlank(after: line, in: lines), below.prefixes.quotes.isEmpty else {
            return 0
        }
        guard below.kind == .prose, !below.prefixes.markers.isEmpty else {
            return quoteColumn(below, in: lines)
        }
        // An item's quotes and lazy lines don't say which item they're in: the line that does is further up.
        var column = Int.max
        var current = line
        for _ in 0..<listScanLimit {
            guard let above = lines.previous(before: current), above.kind != .frontMatter else {
                return 0
            }
            current = above
            let prefixes = above.prefixes
            if above.isBlank {
                continue
            }
            if let quote = prefixes.quotes.first, prefixes.markers.first.map({ $0.range.lowerBound > quote.lowerBound }) ?? true {
                guard quote.lowerBound > 0 else {
                    return 0
                }
                column = min(column, quote.lowerBound)
                continue
            }
            if above.kind == .prose, prefixes.markers.isEmpty, continues(above, in: lines) {
                continue
            }
            // A marker inside a quote counts from the quote: the item holding the quote is the last before it.
            let holder = above.kind == .prose ? prefixes.markers.last { $0.base == 0 } : nil
            return min(column, holder?.contentColumn ?? quoteColumn(above, in: lines))
        }
        return 0
    }

    private static func nonBlank(after line: SourceLine, in lines: SourceLines) -> SourceLine? {
        var current = line
        for _ in 0..<listScanLimit {
            guard let next = lines.next(after: current) else {
                return nil
            }
            if !next.isBlank {
                return next
            }
            current = next
        }
        return nil
    }

    private static func insertQuote(on line: SourceLine, atColumn column: Int, into builder: inout SourceEditBuilder) {
        let quoteEnd = column > 0 ? line.prefixes.quoteEnd : 0
        let spaces = SourceLinePrefixes.spacesEnd(line.units, from: quoteEnd) - quoteEnd
        let place = quoteEnd + min(column, spaces)
        let padding = place == line.units.count ? String(repeating: " ", count: column - min(column, spaces)) : ""
        builder.insert(padding + (place == line.units.count ? ">" : "> "), at: line.start + place)
    }

    /// A line's outermost `>` and the space after it: in a fence, where the fence's quotes put it.
    private static func quoteMarker(of line: SourceLine) -> Range<Int>? {
        if case .fencedCode(let open) = line.state, open.quoteDepth == 0 {
            return nil
        }
        return line.prefixes.quotes.first
    }
}
