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
        var written: [Int: (marker: String, column: Int)] = [:]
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
            quoteDepth = marker.quoteDepth
            var children: [SourceLine] = []
            var pending: [SourceLine] = []
            var current = line
            while let next = lines.next(after: current), children.count + pending.count < SourceCommands.itemLineLimit {
                current = next
                guard let holds = SourceCommands.item(marker, quoteDepth: quoteDepth, holds: next) else {
                    pending.append(next)
                    continue
                }
                guard holds else {
                    break
                }
                children += pending + [next]
                pending = []
            }
            self.children = children
        }
    }

    /// Whether the item marked `marker` in `quoteDepth` quotes goes on through `line`, a line after it; nil for a blank
    /// line in its quotes, which is the item's only if it goes on after it.
    static func item(_ marker: SourceLinePrefixes.Marker, quoteDepth: Int, holds line: SourceLine) -> Bool? {
        let prefixes = line.prefixes
        guard line.kind != .frontMatter, prefixes.quotes.count >= quoteDepth || line.kind == .code else {
            return false
        }
        // A blank line in a fence is pending as one outside it is.
        if line.isBlank, line.kind == .code || prefixes.quotes.count == quoteDepth {
            return nil
        }
        let indent = indentation(of: line, quoteDepth: quoteDepth)
        // A new item goes in it only from its text column: left of that, it's in a list beside it.
        if line.kind == .prose, let first = prefixes.markers.first(where: { $0.quoteDepth == quoteDepth }), first.column == indent {
            return indent >= marker.contentColumn
        }
        return indent > marker.column
    }

    /// An item whose text moves `columns` right, or left when negative, as its marker changes.
    struct ItemShift {
        let line: SourceLine
        let marker: SourceLinePrefixes.Marker
        let columns: Int
    }

    /// Moves the lines under each of `items`, in order, by its shift: in one pass, each line by the sum of the shifts
    /// of the items it's under, so a nested item's lines don't move twice in the same place. `moved` hears how far, by
    /// quote depth, the items above each of `items` move its line; `ended` of each item with lines under it, by its
    /// index, as the line after them comes.
    static func shiftLines(
        under items: [ItemShift], in lines: SourceLines, into builder: inout SourceEditBuilder,
        moved: (ItemShift, [Int: Int]) -> Void = { _, _ in }, ended: (Int, SourceLine) -> Void = { _, _ in }
    ) {
        guard var current = items.first?.line else {
            return
        }
        var open: [OpenItem] = []
        var next = 0
        var past = 0
        while true {
            while let top = open.last, item(top.item.marker, quoteDepth: top.item.marker.quoteDepth, holds: current) == false {
                open.removeLast()
                if top.holds {
                    ended(top.index, current)
                }
            }
            let shifts = shift(current, under: &open, into: &builder)
            if next < items.count, items[next].line.start == current.start {
                moved(items[next], shifts)
                open.append(OpenItem(item: items[next], index: next))
                next += 1
            }
            if open.isEmpty, next < items.count {
                current = items[next].line
                continue
            }
            if next == items.count {
                past += 1
            }
            guard !open.isEmpty, past <= itemLineLimit, let following = lines.next(after: current) else {
                return
            }
            current = following
        }
    }

    /// Moves `line` by the shifts of the items in `open` it's in, each in its item's quotes.
    @discardableResult
    private static func shift(
        _ line: SourceLine, under open: inout [OpenItem], into builder: inout SourceEditBuilder
    ) -> [Int: Int] {
        var shifts: [Int: Int] = [:]
        for index in open.indices {
            let entry = open[index].item
            let quoteDepth = entry.marker.quoteDepth
            if item(entry.marker, quoteDepth: quoteDepth, holds: line) == true {
                open[index].holds = true
                shifts[quoteDepth, default: 0] += entry.columns
            }
        }
        for (quoteDepth, columns) in shifts.sorted(by: { $0.key < $1.key }) {
            if columns > 0 {
                builder.insert(String(repeating: " ", count: columns), at: line.start + base(of: line, quoteDepth: quoteDepth))
            } else if columns < 0 {
                removeSpaces(-columns, from: line, quoteDepth: quoteDepth, into: &builder)
            }
        }
        return shifts
    }

    /// An item `shiftLines` is in, `index` in its items: `holds` once a line under it comes.
    private struct OpenItem {
        let item: ItemShift
        let index: Int
        var holds = false
    }

    /// The quotes outside `item`'s marker, as a blank line in them repeats them, once moved by `shifts`, columns by
    /// quote depth: a quote its text starts with is the item's own.
    static func quotePrefix(of item: ItemShift, shiftedBy shifts: [Int: Int]) -> String {
        let line = item.line
        let depth = item.marker.quoteDepth
        var units = Array(line.prefixes.quotePrefix(in: line.units).utf16.prefix(base(of: line, quoteDepth: depth)))
        // The deepest first, so each place is still where it was.
        for (quoteDepth, columns) in shifts.sorted(by: { $0.key > $1.key }) where quoteDepth <= depth {
            let place = min(base(of: line, quoteDepth: quoteDepth), units.count)
            if columns > 0 {
                units.insert(contentsOf: repeatElement(0x20, count: columns), at: place)
            } else {
                var end = place
                while end < units.count, end - place < -columns, units[end] == 0x20 {
                    end += 1
                }
                units.removeSubrange(place..<end)
            }
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    /// The lines after `run`, a run of lines, that the items open at its end go on through.
    static func linesUnderItems(endingIn run: [SourceLine], in lines: SourceLines) -> [SourceLine] {
        var open: [(marker: SourceLinePrefixes.Marker, quoteDepth: Int)] = []
        for line in run {
            while let top = open.last, item(top.marker, quoteDepth: top.quoteDepth, holds: line) == false {
                open.removeLast()
            }
            if line.kind == .prose, let marker = line.prefixes.markers.first {
                open.append((marker, marker.quoteDepth))
            }
        }
        // The outermost holds the rest.
        guard let outer = open.first, var current = run.last else {
            return []
        }
        var after: [SourceLine] = []
        var pending: [SourceLine] = []
        while let next = lines.next(after: current), after.count + pending.count < itemLineLimit {
            current = next
            guard let holds = item(outer.marker, quoteDepth: outer.quoteDepth, holds: next) else {
                pending.append(next)
                continue
            }
            guard holds else {
                break
            }
            after += pending + [next]
            pending = []
        }
        return after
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
    /// markers and columns items indented before it in the same command were given, by their lines' starts.
    private static func indent(
        _ item: Item, in lines: SourceLines, written: inout [Int: (marker: String, column: Int)], into builder: inout SourceEditBuilder
    ) -> Bool {
        let own = markerText(item.marker, of: item.line)
        // An item after one of another kind starts a list of its own, with no item before it to go under.
        guard let sibling = neighbor(of: item, in: lines, closedByText: true, where: { $0.column == item.marker.column }),
              isSameKind(markerText(sibling.marker, of: sibling.line), own) else {
            return true
        }
        // It joins the list under the item before, taking that list's marker and column, or opens one, which an ordered
        // list does only from 1: one starting later can't interrupt the item's text, which would take it in. An item
        // before it indented by the same command has already moved its own lines under it.
        let sublist = sublistColumn(in: sibling, before: item, in: lines)
        let nested = sublist.flatMap { sub in
            neighbor(of: item, in: lines, closedByText: true) { $0.column == item.marker.column || $0.column == sub }
        }.flatMap { found in
            found.marker.column == sublist && !isClosed(after: found.line, at: found.marker.contentColumn, before: item, in: lines)
                ? (markerText(found.marker, of: found.line), found.marker.column) : nil
        }
        let joined = written[sibling.line.start] ?? nested
        let column = joined?.column ?? sibling.marker.contentColumn
        let shift = column - item.marker.column
        guard shift > 0, depth(of: item, in: lines) <= ContainerPath.maximumDepth else {
            return shift <= 0
        }
        let line = item.line
        builder.insert(String(repeating: " ", count: shift), at: line.start + base(of: line, quoteDepth: item.quoteDepth))
        let marker = joined.map { nextMarker(after: $0.marker) } ?? (item.marker.number == nil ? own : "1" + own.drop { $0.isNumber })
        written[line.start] = (marker, column)
        rewrite(item, marker: marker, replacing: own, shiftingChildrenBy: shift, into: &builder)
        return true
    }

    /// The column of the list in `sibling`, the item before `item`: its first marker past the sibling's, which may sit
    /// up to 3 columns past its text's, or on its own line.
    private static func sublistColumn(
        in sibling: (marker: SourceLinePrefixes.Marker, line: SourceLine), before item: Item, in lines: SourceLines
    ) -> Int? {
        let column = sibling.marker.contentColumn
        var current = sibling.line
        var markers = sibling.line.prefixes.markers.filter { $0.quoteDepth == item.quoteDepth && $0.column > sibling.marker.column }
        while markers.isEmpty, let next = lines.next(after: current), next.start < item.line.start {
            current = next
            if next.kind == .prose {
                markers = next.prefixes.markers.filter { $0.quoteDepth == item.quoteDepth && $0.column > item.marker.column }
            }
        }
        return markers.first.flatMap { (column..<(column + 4)).contains($0.column) ? $0.column : nil }
    }

    /// Whether a block between `last`, an item of a list whose text is at `column`, and `item` ends that list: one left
    /// of that text that can't go on its paragraph lazily (a fence, quote, heading, or break), or any after a blank line.
    private static func isClosed(after last: SourceLine, at column: Int, before item: Item, in lines: SourceLines) -> Bool {
        var current = last
        var afterBlank = false
        while let next = lines.next(after: current), next.start < item.line.start {
            current = next
            let prefixes = next.prefixes
            let startsBlock = afterBlank || next.kind == .code || prefixes.heading != nil || prefixes.isThematicBreak
                || prefixes.quotes.count > item.quoteDepth
            if !next.isBlank, startsBlock, !prefixes.markers.contains(where: { $0.quoteDepth == item.quoteDepth }),
               indentation(of: next, quoteDepth: item.quoteDepth) < column {
                return true
            }
            afterBlank = next.isBlank
        }
        return false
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

    /// Outdents `item`, returning its text's new column when it stays in a list.
    private static func outdent(_ item: Item, commandEnd: Int, in lines: SourceLines, into builder: inout SourceEditBuilder) -> Int? {
        // At column 0 there's no parent to look for, and the look would go up the whole list for each item (⌘A).
        // A marker left of the item's but whose text starts past it is a list beside it, not its parent.
        if item.marker.column > 0,
           let parent = neighbor(of: item, in: lines, where: { $0.column < item.marker.column && $0.contentColumn <= item.marker.column }) {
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
        let end = prefixes.end(of: item.marker)
        builder.delete((item.line.start + item.marker.range.lowerBound)..<(item.line.start + end))
        let removed = ItemShift(line: item.line, marker: item.marker, columns: 0)
        separate(removed, through: item.children.last ?? item.line, commandEnd: commandEnd, in: lines, into: &builder)
        let width = end - item.marker.range.lowerBound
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
    /// `closedByText`: a fence or a block no deeper than the item's marker ends the item's list there (a lazy line,
    /// which goes on a paragraph above it, is an item's).
    private static func neighbor(
        of item: Item, in lines: SourceLines, closedByText: Bool = false, where matches: (SourceLinePrefixes.Marker) -> Bool
    ) -> (marker: SourceLinePrefixes.Marker, line: SourceLine)? {
        var current = item.line
        // The leftmost marker passed: an item whose text starts right of it was closed by that marker's list.
        var lowest = Int.max
        for _ in 0..<listScanLimit {
            guard let previous = lines.previous(before: current), previous.kind != .frontMatter else {
                return nil
            }
            current = previous
            let prefixes = previous.prefixes
            // An item's first line can open a fence: its marker is read as any other.
            let isCode = previous.kind == .code && prefixes.markers.isEmpty
            if closedByText, isCode, previous.state == .normal || previous.next == .normal,
               indentation(of: previous, quoteDepth: item.quoteDepth) <= item.marker.column {
                // A fence no deeper than the marker is outside any item before it.
                return nil
            }
            if isCode || (previous.kind == .prose && previous.isBlank) {
                continue
            }
            guard prefixes.quotes.count >= item.quoteDepth else {
                return nil
            }
            // Markers inside a quote deeper than the item's are in another list.
            let deeper = prefixes.quotes.count > item.quoteDepth ? prefixes.quotes[item.quoteDepth].lowerBound : Int.max
            if let marker = prefixes.markers.last(where: { $0.range.lowerBound < deeper && matches($0) }) {
                return marker.contentColumn <= lowest ? (marker, previous) : nil
            }
            if let first = prefixes.markers.first(where: { $0.range.lowerBound < deeper }) {
                lowest = min(lowest, first.column)
                // A list beside the item, left of it but with its text right of it, is in what holds the item.
                if !closedByText, first.column < item.marker.column, first.contentColumn > item.marker.column {
                    continue
                }
            }
            let indentation = indentation(of: previous, quoteDepth: item.quoteDepth)
            if indentation < item.marker.column || closedByText && indentation == item.marker.column && !continues(previous, in: lines) {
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
