import Foundation

/// Format ▸ Indent and Outdent: the list items whose markers the selection covers, each with the lines under it, a level
/// in, under the item before, or out, to its parent's column; a top-level item out of its list loses its marker, as the
/// rendered view takes its list style off.
extension SourceCommands {
    public static func shiftItems(outward: Bool, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        let lines = SourceLines(text: text, states: states)
        let selection = selection.location..<NSMaxRange(selection)
        var builder = SourceEditBuilder()
        var movedThrough = -1
        var refused = false
        var written: [Int: String] = [:]
        var lastOutdented: (item: Item, textColumn: Int)?
        lines.forEachLine(covering: selection) { line in
            guard !refused, line.start > movedThrough, line.kind == .prose, let marker = line.prefixes.markers.first else {
                return
            }
            let item = Item(line: line, marker: marker, in: lines)
            movedThrough = item.end
            if outward {
                lastOutdented = outdent(item, commandEnd: selection.upperBound, in: lines, into: &builder).map { (item, $0) }
            } else if !indent(item, in: lines, written: &written, into: &builder) {
                refused = true
            }
        }
        guard !refused else {
            return nil
        }
        if let lastOutdented {
            carryFollowing(lastOutdented.item, toTextColumn: lastOutdented.textColumn, in: lines, into: &builder)
        }
        return builder.edit(in: text, selecting: selection)
    }

    /// The items after `item` in the list it left, and what else its parent held after it, go under it at its new text
    /// column, as the rendered view's outdent takes them; an ordered list there right under its text starts at 1, or it
    /// couldn't interrupt that text.
    private static func carryFollowing(_ item: Item, toTextColumn column: Int, in lines: SourceLines, into builder: inout SourceEditBuilder) {
        let shift = column - item.marker.column
        var current = item.children.last ?? item.line
        var separated = false
        var renumbered = false
        for _ in 0..<itemLineLimit {
            guard let next = lines.next(after: current), next.kind != .frontMatter else {
                return
            }
            current = next
            if next.kind == .prose, next.isBlank, next.prefixes.quotes.count <= item.quoteDepth {
                separated = true
                continue
            }
            guard next.prefixes.quotes.count >= item.quoteDepth || next.kind == .code,
                  indentation(of: next, quoteDepth: item.quoteDepth) >= item.marker.column else {
                return
            }
            if shift > 0 {
                builder.insert(String(repeating: " ", count: shift), at: next.start + base(of: next, quoteDepth: item.quoteDepth))
            } else if shift < 0 {
                removeSpaces(-shift, from: next, quoteDepth: item.quoteDepth, into: &builder)
            }
            if !renumbered, next.kind == .prose, let marker = next.prefixes.markers.first, marker.column == item.marker.column {
                renumbered = true
                if !separated, let number = marker.number, number != 1 {
                    let start = next.start + marker.range.lowerBound
                    builder.replace(start..<(start + String(number).utf16.count), with: "1")
                }
            }
        }
    }

    /// Whether the selection's first line is a list item's.
    public static func canShiftItems(outward: Bool, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> Bool {
        let line = SourceLines(text: text, states: states).line(at: selection.location)
        return line.kind == .prose && !line.prefixes.markers.isEmpty
    }

    /// An item's marker line and the lines under it: those after it that are blank or indented past its marker, up to the
    /// last that isn't blank.
    private struct Item {
        let line: SourceLine
        let marker: SourceLinePrefixes.Marker
        let quoteDepth: Int
        /// The lines under it, its own excluded.
        let children: [SourceLine]

        /// Where its last line ends.
        var end: Int {
            (children.last ?? line).range.upperBound - 1
        }

        init(line: SourceLine, marker: SourceLinePrefixes.Marker, in lines: SourceLines) {
            self.line = line
            self.marker = marker
            quoteDepth = line.prefixes.quotes.count
            var children: [SourceLine] = []
            var pending: [SourceLine] = []
            var current = line
            while let next = lines.next(after: current), children.count + pending.count < SourceCommands.itemLineLimit {
                current = next
                let prefixes = next.prefixes
                guard next.kind != .frontMatter, prefixes.quotes.count >= quoteDepth || next.kind == .code else {
                    break
                }
                if next.kind == .prose, next.isBlank, prefixes.quotes.count == quoteDepth {
                    pending.append(next)
                    continue
                }
                guard SourceCommands.indentation(of: next, quoteDepth: quoteDepth) > marker.column else {
                    break
                }
                children += pending + [next]
                pending = []
            }
            self.children = children
        }
    }

    /// The most lines under an item a command moves with it.
    static let itemLineLimit = 100_000

    /// Where a line's text, first marker, or a quote deeper than `quoteDepth` starts, past `quoteDepth` quotes: a quote
    /// in an item is the item's, like its text.
    private static func indentation(of line: SourceLine, quoteDepth: Int) -> Int {
        let prefixes = line.prefixes
        guard prefixes.quotes.count > quoteDepth else {
            return indentation(of: line)
        }
        let quote = prefixes.quotes[quoteDepth].lowerBound
        let start = prefixes.markers.first.map { min($0.range.lowerBound, quote) } ?? quote
        return start - base(of: line, quoteDepth: quoteDepth)
    }

    /// Where `line`'s indentation inside `quoteDepth` quotes starts.
    private static func base(of line: SourceLine, quoteDepth: Int) -> Int {
        let quotes = line.prefixes.quotes
        guard quoteDepth > 0 else {
            return 0
        }
        return quotes.count >= quoteDepth ? quotes[quoteDepth - 1].upperBound : line.prefixes.quoteEnd
    }

    /// Where a line's text or first marker starts, past its quotes.
    static func indentation(of line: SourceLine) -> Int {
        let prefixes = line.prefixes
        if line.kind == .code {
            return SourceLinePrefixes.spacesEnd(line.units, from: prefixes.quoteEnd) - prefixes.quoteEnd
        }
        return prefixes.markers.first?.column ?? prefixes.contentStart - prefixes.quoteEnd
    }

    /// Indents `item` under the item before it at its column. Returns false when it can't go deeper. `written` holds the
    /// markers items indented before it in the same command were given, by their lines' starts.
    private static func indent(
        _ item: Item, in lines: SourceLines, written: inout [Int: String], into builder: inout SourceEditBuilder
    ) -> Bool {
        let own = markerText(item.marker, of: item.line)
        // An item after one of another kind starts a list of its own, with no item before it to go under.
        guard let sibling = neighbor(of: item, in: lines, where: { $0.column == item.marker.column }),
              isSameKind(markerText(sibling.marker, of: sibling.line), own) else {
            return true
        }
        let column = sibling.marker.contentColumn
        let shift = column - item.marker.column
        guard shift > 0, depth(of: item, in: lines) <= ContainerPath.maximumDepth else {
            return shift <= 0
        }
        let line = item.line
        builder.insert(String(repeating: " ", count: shift), at: line.start + base(of: line, quoteDepth: item.quoteDepth))
        // It joins the list under the item before, taking that list's marker, or opens one, which an ordered list does
        // only from 1: one starting later can't interrupt the item's text, which would take it in. An item before it
        // indented by the same command has already moved its own lines under it.
        let nested = neighbor(of: item, in: lines) { $0.column == item.marker.column || $0.column == column }
        let joined = written[sibling.line.start] ?? nested.flatMap { $0.marker.column == column ? markerText($0.marker, of: $0.line) : nil }
        let marker = joined.map(nextMarker(after:)) ?? (item.marker.number == nil ? own : "1" + own.drop { $0.isNumber })
        written[line.start] = marker
        rewrite(item, marker: marker, replacing: own, shiftingChildrenBy: shift, into: &builder)
        return true
    }

    /// Writes `marker` in place of `own`, and moves the lines under the item by `shift`, and by the difference in the
    /// markers' widths, so they stay at its text's column.
    private static func rewrite(
        _ item: Item, marker: String, replacing own: String, shiftingChildrenBy shift: Int, into builder: inout SourceEditBuilder
    ) {
        if marker != own {
            let start = item.line.start + item.marker.range.lowerBound
            builder.replace(start..<(start + own.utf16.count), with: marker)
        }
        let childShift = shift + marker.utf16.count - own.utf16.count
        // A blank line holding a quote of the item's own moves with it, or that quote would split there.
        for line in item.children where !line.isBlank || line.kind == .code || line.prefixes.quotes.count > item.quoteDepth {
            if childShift > 0 {
                builder.insert(String(repeating: " ", count: childShift), at: line.start + base(of: line, quoteDepth: item.quoteDepth))
            } else {
                removeSpaces(-childShift, from: line, quoteDepth: item.quoteDepth, into: &builder)
            }
        }
    }

    /// Whether items marked `one` and `other` go in the same list: the same bullet, or numbers with the same delimiter.
    private static func isSameKind(_ one: String, _ other: String) -> Bool {
        let ordered = one.first?.isNumber == true
        guard ordered == (other.first?.isNumber == true) else {
            return false
        }
        return ordered ? one.last == other.last : one == other
    }

    /// A marker as written, without the spaces after it (`2.`, `-`).
    private static func markerText(_ marker: SourceLinePrefixes.Marker, of line: SourceLine) -> String {
        line.text(marker.range).trimmingCharacters(in: .whitespaces)
    }

    /// The marker of the item after one marked `marker`: the next number, or the same bullet.
    private static func nextMarker(after marker: String) -> String {
        let digits = marker.prefix { $0.isASCII && $0.isNumber }
        guard let number = Int(digits) else {
            return marker
        }
        return String(number + 1) + marker.dropFirst(digits.count)
    }

    /// Outdents `item`, returning its text's new column when it stays in a list.
    private static func outdent(_ item: Item, commandEnd: Int, in lines: SourceLines, into builder: inout SourceEditBuilder) -> Int? {
        // At column 0 there's no parent to look for, and the look would go up the whole list for each item (⌘A).
        if item.marker.column > 0, let parent = neighbor(of: item, in: lines, where: { $0.column < item.marker.column }) {
            let width = item.marker.column - parent.marker.column
            // It goes on the parent's list, in that list's kind of marker.
            let own = markerText(item.marker, of: item.line)
            let parentMarker = markerText(parent.marker, of: parent.line)
            let marker = isSameKind(own, parentMarker) ? own : nextMarker(after: parentMarker)
            removeSpaces(width, from: item.line, quoteDepth: item.quoteDepth, into: &builder)
            rewrite(item, marker: marker, replacing: own, shiftingChildrenBy: -width, into: &builder)
            return item.marker.contentColumn - width + marker.utf16.count - own.utf16.count
        }
        // Out of the list: the marker goes, and the lines under it come back by its width.
        let prefixes = item.line.prefixes
        builder.delete((item.line.start + item.marker.range.lowerBound)..<(item.line.start + prefixes.contentStart))
        separate(item.line, through: item.children.last ?? item.line, commandEnd: commandEnd, in: lines, into: &builder)
        let width = prefixes.contentStart - item.marker.range.lowerBound
        for line in item.children {
            removeSpaces(width, from: line, quoteDepth: item.quoteDepth, into: &builder)
        }
        return nil
    }

    private static func removeSpaces(_ count: Int, from line: SourceLine, quoteDepth: Int, into builder: inout SourceEditBuilder) {
        let start = base(of: line, quoteDepth: quoteDepth)
        var end = start
        while end < line.units.count, end - start < count, line.units[end] == 0x20 {
            end += 1
        }
        if end > start {
            builder.delete((line.start + start)..<(line.start + end))
        }
    }

    /// The nearest marker above `item`, in the same quotes, that `matches`: going up past blank lines and deeper lines,
    /// and stopping at a line less indented than the marker that doesn't match.
    private static func neighbor(
        of item: Item, in lines: SourceLines, where matches: (SourceLinePrefixes.Marker) -> Bool
    ) -> (marker: SourceLinePrefixes.Marker, line: SourceLine)? {
        var current = item.line
        for _ in 0..<listScanLimit {
            guard let previous = lines.previous(before: current), previous.kind != .frontMatter else {
                return nil
            }
            current = previous
            let prefixes = previous.prefixes
            if previous.kind == .code || (previous.kind == .prose && previous.isBlank) {
                continue
            }
            guard prefixes.quotes.count >= item.quoteDepth else {
                return nil
            }
            // Markers inside a quote deeper than the item's are in another list.
            let deeper = prefixes.quotes.count > item.quoteDepth ? prefixes.quotes[item.quoteDepth].lowerBound : Int.max
            if let marker = prefixes.markers.last(where: { $0.range.lowerBound < deeper && matches($0) }) {
                return (marker, previous)
            }
            if indentation(of: previous, quoteDepth: item.quoteDepth) < item.marker.column {
                return nil
            }
        }
        return nil
    }

    /// The containers the deepest line under `item` would sit in once indented: its quotes, the items above it, and the
    /// levels below it, which can only be told apart by their columns.
    private static func depth(of item: Item, in lines: SourceLines) -> Int {
        var depth = item.quoteDepth + 2
        var column = item.marker.column
        var current = item.line
        for _ in 0..<listScanLimit {
            guard column > 0, let previous = lines.previous(before: current), previous.kind == .prose else {
                break
            }
            current = previous
            if let marker = previous.prefixes.markers.last(where: { $0.column < column }) {
                depth += 1
                column = marker.column
            }
        }
        let below = Set(item.children.compactMap { $0.kind == .prose ? $0.prefixes.markers.first?.column : nil }.filter { $0 > item.marker.column })
        return depth + below.count
    }
}
