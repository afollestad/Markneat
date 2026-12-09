import Foundation

/// Bulleted, Numbered, and Task List, line by line: each selected line an item, numbered on from the item before.
extension SourceCommands {
    /// Whether `line`'s innermost item already has `style`.
    static func has(_ style: BlockStyle, _ line: SourceLine) -> Bool {
        guard let marker = line.prefixes.innermost else {
            return false
        }
        switch style {
        case .bulletedList:
            return marker.number == nil && marker.box == nil
        case .numberedList:
            return marker.number != nil && marker.box == nil
        case .taskList:
            return marker.box != nil
        default:
            return false
        }
    }

    static func applyList(
        _ style: BlockStyle, over selection: Range<Int>, in lines: SourceLines, into builder: inout SourceEditBuilder
    ) -> Bool {
        let (eligible, ends) = listLines(over: selection, in: lines)
        guard !eligible.isEmpty else {
            return false
        }
        let removing = eligible.allSatisfy { has(style, $0) }
        // cmark-gfm finds a task box only on a line that starts with its item's marker, never after a quote's `>`.
        if style == .taskList, !removing, eligible.contains(where: { !$0.prefixes.quotes.isEmpty }) {
            return false
        }
        if removing {
            removeMarkers(from: eligible, commandEnd: selection.upperBound, in: lines, into: &builder)
            return true
        }
        let marking = Set(eligible.lazy.filter { $0.prefixes.innermost == nil }.map(\.start))
        if eligible.contains(where: { takesInTable(below: $0, in: lines, reading: .max) { marking.contains($0.start) } }) {
            return false
        }
        var numbering = Numbering(style, from: eligible[0], in: lines)
        // Items whose markers change width, with how far their text moves.
        var moved: [ItemShift] = []
        for (index, line) in eligible.enumerated() {
            let prefixes = line.prefixes
            let marker = prefixes.innermost
            let key = NumberKey(line, marker: marker)
            numbering.end(ends[index] ?? [], before: key, in: line)
            if has(style, line) {
                numbering.counts[key] = marker?.number.map { $0 + 1 } ?? numbering.counts[key]
                numbering.kinds[key] = marker.map { kind(of: line.text($0.range)) }
                continue
            }
            let written = newMarker(style, replacing: marker, of: line, kind: numbering.kinds[key], numbers: &numbering.counts[key, default: 1])
            numbering.kinds[key] = kind(of: written)
            if style == .taskList, let number = marker?.number {
                numbering.counts[key] = number + 1
            }
            if let marker {
                builder.replace((line.start + marker.range.lowerBound)..<(line.start + prefixes.end(of: marker)), with: written)
                // Its text follows the marker and one space; a task's box is text.
                let units = Array(written.utf16)
                let width = (units.firstIndex(of: 0x20) ?? units.count) + 1
                moved.append(ItemShift(line: line, marker: marker, columns: marker.column + width - marker.contentColumn))
            } else {
                builder.insert(written, at: line.start + prefixes.contentStart)
            }
        }
        // The lines under them follow their text, or a wider marker would leave them out of it, and a narrower one
        // could make them code.
        shiftLines(under: moved, in: lines, into: &builder)
        return true
    }

    /// Takes the innermost marker off each of `eligible`, making it a paragraph, and moves the lines under it left with
    /// its text, or four spaces in would make them code.
    private static func removeMarkers(from eligible: [SourceLine], commandEnd: Int, in lines: SourceLines, into builder: inout SourceEditBuilder) {
        let moved = eligible.compactMap { line in
            line.prefixes.innermost.map { ItemShift(line: line, marker: $0, columns: $0.column - $0.contentColumn) }
        }
        // How far the items above move each one, in order, which the blank lines around it follow.
        var shifts: [[Int: Int]] = []
        var ends: [(item: Int, next: SourceLine)] = []
        shiftLines(under: moved, in: lines, into: &builder) { _, shift in
            shifts.append(shift)
        } ended: { item, next in
            ends.append((item, next))
        }
        // Where blank lines go in, so text, or the lines under an item, ending at the same line put in one.
        var separated = Set<Int>()
        for (index, item) in moved.enumerated() {
            let line = item.line
            builder.delete((line.start + item.marker.range.lowerBound)..<(line.start + line.prefixes.end(of: item.marker)))
            let last = textEnd(from: line, in: lines)
            if let place = separate(item, through: last, shiftedBy: shifts[index], commandEnd: commandEnd, in: lines, into: &builder) {
                separated.insert(place)
            }
        }
        for end in ends where end.next.start >= commandEnd && separated.insert(end.next.start).inserted {
            separate(moved[end.item], lastUnder: end.next, shiftedBy: shifts[end.item], in: lines, into: &builder)
        }
    }

    /// The marker `style` writes in place of `marker`. It takes `kind`, the bullet or delimiter of the list it goes
    /// on, so it joins that list rather than starting one; a task keeps its own marker's.
    private static func newMarker(
        _ style: BlockStyle, replacing marker: SourceLinePrefixes.Marker?, of line: SourceLine, kind: String?, numbers: inout Int
    ) -> String {
        let isOrdered = kind == "." || kind == ")"
        switch style {
        case .numberedList:
            defer {
                numbers += 1
            }
            return "\(numbers)\(isOrdered ? kind ?? "." : ".") "
        case .taskList:
            if let marker {
                return line.text(marker.range).trimmingCharacters(in: .whitespaces) + " [ ] "
            }
            guard isOrdered, let kind else {
                return (kind ?? "-") + " [ ] "
            }
            defer {
                numbers += 1
            }
            return "\(numbers)\(kind) [ ] "
        default:
            return ((isOrdered ? nil : kind) ?? "-") + " "
        }
    }

    /// A marker's bullet, or an ordered one's delimiter.
    private static func kind(of marker: String) -> String {
        let token = marker.trimmingCharacters(in: .whitespaces).prefix { $0 != " " }
        return token.last.map { $0 == "." || $0 == ")" ? String($0) : String(token) } ?? "-"
    }

    /// The item before `line` in the list at `column`, going up past blank lines and deeper items' text.
    private static func previousMarker(
        before line: SourceLine, column: Int, depth: Int, in lines: SourceLines
    ) -> (marker: SourceLinePrefixes.Marker, line: SourceLine)? {
        var current = line
        for _ in 0..<listScanLimit {
            guard let previous = lines.previous(before: current), previous.kind != .frontMatter,
                  previous.prefixes.quotes.count >= depth else {
                return nil
            }
            current = previous
            let quotes = previous.prefixes.quotes
            // A quote deeper than the list's is a block at its `>`, unless an item before it holds it.
            let deeper = quotes.count > depth ? quotes[depth].lowerBound : nil
            // Markers outside the line's quotes hold the quote; those past a deeper one are in it.
            let markers = previous.prefixes.markers.filter { $0.quoteDepth == depth }
            let base = depth > 0 ? quotes[depth - 1].upperBound : 0
            let own = previous.kind == .code ? indentation(of: previous) : previous.prefixes.contentStart - previous.prefixes.quoteEnd
            let indent = markers.first?.column ?? deeper.map { $0 - base } ?? own
            // An item's first line can open a fence: its marker is read as any other.
            if previous.kind == .code, markers.isEmpty, deeper == nil {
                // A fence at the list's column or left of it is outside the item before it.
                if previous.state == .normal || previous.next == .normal, indent <= column {
                    return nil
                }
                continue
            }
            if previous.isBlank, deeper == nil {
                continue
            }
            if let marker = markers.first(where: { $0.column == column }) {
                return (marker, previous)
            }
            // A block at the list's column, not in an item, has ended it; one less indented has left it.
            if markers.isEmpty ? indent <= column : indent < column {
                return nil
            }
        }
        return nil
    }

    /// The next number in each list a command writes markers in, and the bullet or delimiter they take.
    private struct Numbering {
        var counts: [NumberKey: Int] = [:]
        var kinds: [NumberKey: String] = [:]

        init(_ style: BlockStyle, from first: SourceLine, in lines: SourceLines) {
            let key = NumberKey(first, marker: first.prefixes.innermost)
            guard let sibling = previousMarker(before: first, column: key.column, depth: key.quoteDepth, in: lines) else {
                return
            }
            counts[key] = sibling.marker.number.map { $0 + 1 }
            kinds[key] = kind(of: sibling.line.text(sibling.marker.range))
        }

        /// Ends the lists the blocks at `ends` close, and those deeper than `key`: the next one under another item
        /// starts again.
        mutating func end(_ ends: [NumberKey], before key: NumberKey, in line: SourceLine) {
            let ends = ends + NumberKey.quotes(of: line)
            func isOpen(_ list: NumberKey) -> Bool {
                !ends.contains { list.ends(at: $0) } && (!list.ends(at: key) || list == key)
            }
            counts = counts.filter { isOpen($0.key) }
            kinds = kinds.filter { isOpen($0.key) }
        }
    }

    /// A list numbering counts in: its column, in its quotes.
    private struct NumberKey: Hashable {
        let quoteDepth: Int
        let column: Int
        /// A `>`, which ends only the lists in its own quotes: those deeper go on in the quote it opens.
        var isQuote = false

        init(_ line: SourceLine, column: Int) {
            quoteDepth = line.prefixes.quotes.count
            self.column = column
        }

        /// The list `marker` is in on `line`, or the one a marker put on `line`'s text would start.
        init(_ line: SourceLine, marker: SourceLinePrefixes.Marker?) {
            let prefixes = line.prefixes
            quoteDepth = marker?.quoteDepth ?? prefixes.quotes.count
            column = marker?.column ?? prefixes.contentStart - prefixes.quoteEnd
        }

        private init(quote: Range<Int>, depth: Int, base: Int) {
            quoteDepth = depth
            column = quote.lowerBound - base
            isQuote = true
        }

        /// Each of `line`'s `>`s, at its column in the quotes outside it.
        static func quotes(of line: SourceLine) -> [NumberKey] {
            let quotes = line.prefixes.quotes
            return quotes.indices.map { NumberKey(quote: quotes[$0], depth: $0, base: $0 > 0 ? quotes[$0 - 1].upperBound : 0) }
        }

        /// Whether a block at `other` ends this list: one in fewer quotes, or at its column or left of it.
        func ends(at other: NumberKey) -> Bool {
            quoteDepth > other.quoteDepth && !other.isQuote || quoteDepth == other.quoteDepth && column >= other.column
        }
    }

    /// Whether a marker put on `line` would make a table under its paragraph lazy lines of the new item's text.
    static func takesInTable(
        below line: SourceLine, in lines: SourceLines, reading limit: Int, stoppingAt startsItem: (SourceLine) -> Bool = { _ in false }
    ) -> Bool {
        line.prefixes.innermost == nil && tableRow(under: line, in: lines, reading: limit, stoppingAt: startsItem) != nil
    }

    /// The first row of a table right under the paragraph `line` is a line of, reading at most `limit` lines down and
    /// stopping at a line that starts an item.
    static func tableRow(
        under line: SourceLine, in lines: SourceLines, reading limit: Int, stoppingAt startsItem: (SourceLine) -> Bool = { _ in false }
    ) -> SourceLine? {
        guard !isTableRow(line) else {
            return nil
        }
        var current = line
        for _ in 0..<limit {
            guard let below = lines.next(after: current), below.kind == .prose, !below.isBlank,
                  below.prefixes.quotes.count == line.prefixes.quotes.count, continues(below, in: lines) else {
                return nil
            }
            if isTableRow(below) {
                return below
            }
            if !below.prefixes.markers.isEmpty || startsItem(below) {
                return nil
            }
            current = below
        }
        return nil
    }

    /// Whether `line` goes on the paragraph above it, as a wrapped or lazy line does, rather than starting a block.
    static func continues(_ line: SourceLine, in lines: SourceLines) -> Bool {
        guard line.prefixes.heading == nil, !line.prefixes.isThematicBreak, let above = lines.previous(before: line) else {
            return false
        }
        return above.kind == .prose && !above.isBlank && above.prefixes.heading == nil && !above.prefixes.isThematicBreak
    }

    /// The lines a list style goes on over `selection`, and the lists a block between them ends, by the index of the
    /// eligible line after it.
    private static func listLines(over selection: Range<Int>, in lines: SourceLines) -> (eligible: [SourceLine], ends: [Int: [NumberKey]]) {
        let single = lines.lastLine(of: selection).start == lines.lineStart(at: selection.lowerBound)
        var eligible: [SourceLine] = []
        var ends: [Int: [NumberKey]] = [:]
        // The items open at each line, whose later paragraphs stay in them rather than becoming items; one still ends
        // the lists before it in its item.
        var open: [SourceLinePrefixes.Marker] = []
        lines.forEachLine(covering: selection) { line in
            var held = false
            if !line.isBlank {
                while let last = open.last, item(last, quoteDepth: last.quoteDepth, holds: line) == false {
                    open.removeLast()
                }
                held = line.prefixes.markers.isEmpty && !open.isEmpty && !single
                open += line.prefixes.markers
                // A wrapped line goes on its paragraph, so it ends no list; one starting a block ends those before it.
                if held, line.kind == .prose, continues(line, in: lines),
                   line.prefixes.quotes.count == lines.previous(before: line)?.prefixes.quotes.count {
                    return
                }
            }
            if takesBlockStyle(line), single || !line.isBlank, !held {
                eligible.append(line)
            } else {
                // A blank line ends the quotes it isn't in, and only their lists.
                let own = NumberKey(line, column: line.isBlank ? .max : indentation(of: line))
                ends[eligible.count, default: []] += NumberKey.quotes(of: line) + [own]
            }
        }
        return (eligible, ends)
    }

    /// Whether items marked `one` and `other` go in the same list: the same bullet, or numbers with the same delimiter.
    static func isSameKind(_ one: String, _ other: String) -> Bool {
        let ordered = one.first?.isNumber == true
        guard ordered == (other.first?.isNumber == true) else {
            return false
        }
        return ordered ? one.last == other.last : one == other
    }

    /// A marker as written, without the spaces after it (`2.`, `-`).
    static func markerText(_ marker: SourceLinePrefixes.Marker, of line: SourceLine) -> String {
        line.text(marker.range).trimmingCharacters(in: .whitespaces)
    }

    /// The marker of the item after one marked `marker`: the next number, or the same bullet.
    static func nextMarker(after marker: String) -> String {
        let digits = marker.prefix { $0.isASCII && $0.isNumber }
        guard let number = Int(digits) else {
            return marker
        }
        return String(number + 1) + marker.dropFirst(digits.count)
    }

    /// The most lines a command reads going up or down a list for an item's siblings.
    static let listScanLimit = 1_000
}
