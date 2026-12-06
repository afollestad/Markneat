import Foundation

/// Container markers on lines of their own in the separator before a leaf's first line, as a parse reads them there:
/// item markers, and the bare `>` lines that open a leaf's quotes or close the previous leaf's. cmark-gfm reads a task
/// box only right before its item's own paragraph, on a line that item's marker starts: before anything else (`- [ ] `
/// then a heading) the marker and box get a line of their own, and so does the marker of an item opening before it on
/// the same line (`- - [ ] b` is text; `-` then `  - [ ] b` is a task).
extension Writer {
    /// Writes the marker of each item in `containers`, from `opening` on, that needs a line of its own before a leaf of
    /// `kind` (`ownLineMarker`), one per line. Returns `containers` with those items marked as opening on a line of
    /// their own, and the ones whose markers the leaf's first line starts marked as not, whatever they were read with:
    /// a later save keeping these lines as the leaf's separator takes every marked item's marker for written there
    /// (`writeTrivia`). Also returns the frame the first line opens from.
    mutating func writeOwnLineMarkers(kind: LeafKind, firstLine: [UInt8], containers: ContainerPath, opening: Int) -> (ContainerPath, Int) {
        var (containers, opening) = (containers, opening)
        while let item = Self.ownLineMarker(kind: kind, firstLine: firstLine, containers: containers, opening: opening) {
            output += ownMarkerLine(through: item, from: opening, in: containers)
            output += lineEnding
            containers = marking(containers, ownLine: true, in: item..<(item + 1))
            opening = item + 1
        }
        return (marking(containers, ownLine: false, in: opening..<containers.depth), opening)
    }

    /// The line of the markers of `containers`' items `first` through `item`, the last alone at its end. A plain item's
    /// marker alone sets its text column a column past it: it moves right to keep the frame's, as an empty item's does,
    /// unless it wouldn't read as this item's there (`markerLineFits`). A column it sets otherwise is noted
    /// (`ItemChange`).
    mutating func ownMarkerLine(through item: Int, from first: Int, in containers: ContainerPath) -> [UInt8] {
        let path = ContainerPath(Array(containers.frames.prefix(item + 1)))
        var line = ContainerPrefixes.firstLine(path, opening: first, blank: true)
        if !markerLineFits(line, item: item, in: path) {
            line = ContainerPrefixes.firstLine(path, opening: first)
        }
        line = Self.trimmingSpaces(line)
        if case .listItem(let frame) = containers.frames[item], frame.task == nil {
            let moved = ContainerPrefixes.columns(line) + 1 - ContainerPrefixes.columns(ContainerPrefixes.continuation(path))
            if moved != 0 {
                itemChanges[frame.itemID, default: ItemChange()].contentIndent = frame.contentIndent + moved
                movedColumns.insert(frame.itemID)
            }
        }
        return line
    }

    /// Whether `line`, the marker of the item at `item` in `path` moved right, reads as that item's. The separator's
    /// first marker line has to stay short of the text of the item closing above, or it reads as more of it
    /// (`blankMarkerFits`); a marker line already written closes that item, and a later one has to stay within the 3
    /// columns CommonMark allows before a marker past its enclosing item's text, at the column that item's own marker
    /// line set (which may have moved: `ItemChange`), or it reads as indented code.
    private func markerLineFits(_ line: [UInt8], item: Int, in path: ContainerPath) -> Bool {
        guard separatorHoldsMarker else {
            return blankMarkerFits(line, containers: path)
        }
        // A task's marker line is the same either way: its box follows the marker's spaces.
        guard item > 0, case .listItem(let parent) = path.frames[item - 1], case .listItem(let frame) = path.frames[item],
              frame.task == nil else {
            return true
        }
        let parentPath = ContainerPath(Array(path.frames.prefix(item)))
        let moved = (itemChanges[parent.itemID]?.contentIndent).map { $0 - parent.contentIndent } ?? 0
        let markerStart = ContainerPrefixes.columns(line) - ContainerPrefixes.width(of: frame.marker)
        return markerStart - (ContainerPrefixes.columns(ContainerPrefixes.continuation(parentPath)) + moved) <= 3
    }

    /// Whether this save moved the text column of an item the last leaf with text was in (`movedColumns`): the indent of
    /// a block after it is read against the moved column. (A leaf in such an item that an item closes before is after
    /// one too.)
    var followsMovedColumn: Bool {
        guard !movedColumns.isEmpty, let previousText else {
            return false
        }
        return previousText.containers.frames.contains { $0.listItem.map { movedColumns.contains($0.itemID) } ?? false }
    }

    /// `containers` as written, for every leaf of an item this save wrote otherwise than its frame says
    /// (`itemChanges`), not just the one its marker opens: leaves of one item compare equal (block styles take runs of
    /// them), and a saved model reads as its file does. Also whether the leaf is in an item whose text column moved:
    /// its lines, copied at the old column, may read differently there (indented code and HTML gain or lose spaces),
    /// so the save check compares their content. An item's leaves are contiguous, so one a leaf isn't in is done
    /// with, and once none is left the rest of the file passes through untouched.
    mutating func withItemChanges(_ containers: ContainerPath) -> (containers: ContainerPath, moved: Bool) {
        guard !itemChanges.isEmpty else {
            return (containers, false)
        }
        if let path = changedPath, path.read === containers {
            return (path.written, path.moved)
        }
        var frames = containers.frames
        var (changed, moved, found, shift) = (false, false, 0, 0)
        for index in frames.indices {
            guard case .listItem(var item) = frames[index] else {
                shift = 0
                continue
            }
            let change = itemChanges[item.itemID]
            found += change == nil ? 0 : 1
            moved = moved || change?.contentIndent != nil
            let read = item
            item.opensOnOwnLine = change?.ownLine ?? item.opensOnOwnLine
            // A column the item's marker set lower than the frame's moves what's inside it: an item nested right in it
            // was written where it was, so further in by as much.
            item.contentIndent = (change?.contentIndent ?? item.contentIndent) + shift
            shift = read.contentIndent - (change?.contentIndent ?? read.contentIndent)
            if item != read {
                frames[index] = .listItem(item)
                changed = true
            }
        }
        if found < itemChanges.count {
            itemChanges = itemChanges.filter { id, _ in frames.contains { $0.listItem?.itemID == id } }
        }
        let written = changed ? ContainerPath(frames) : containers
        changedPath = ChangedPath(read: containers, written: written, moved: moved)
        return (written, moved)
    }

    /// The frame `lines`, a leaf's separator read from the file, leave its first line to open from: past the items whose
    /// markers sit on its last lines. Those run through the last item from `shared` on that opens on a line of its own
    /// (its first block on a later line), among the items before any quote; one before it that doesn't shares the line of
    /// the next that does, its first block being that item's list.
    static func openedInSeparator(_ lines: [Line], containers: ContainerPath, shared: Int) -> Int {
        guard let marker = lines.last, LineClassifier.isMarkerOnly(marker.text[...]) else {
            return shared
        }
        var (index, opening) = (shared, shared)
        while index < containers.depth, case .listItem(let item) = containers.frames[index] {
            index += 1
            if item.opensOnOwnLine {
                opening = index
            }
        }
        return opening
    }

    /// The depth each of the last lines of a leaf's separator as read opens the leaf's own quotes to, ahead of its first
    /// line (a quote starting with a bare `>`), by line: `>`s alone, each opening no fewer than the one before. Not one
    /// right under another block's last line, where it could read as more of that block (an HTML block's).
    private func earlyQuoteDepths(_ lines: [Line], containers: ContainerPath, shared: Int, open: Int) -> [Int: Int] {
        var depths: [Int: Int] = [:]
        var (limit, first) = (containers.depth - shared, lines.count)
        while first > 0, case let text = lines[first - 1].text, case let early = text.count(where: { $0 == UInt8(ascii: ">") }) - open,
              early > 0, early <= limit, Self.isBlankLine(lines[first - 1]),
              containers.frames[shared..<(shared + early)].allSatisfy({ $0.listItem == nil }) {
            first -= 1
            depths[first] = shared + early
            limit = early
        }
        if first == 0, previous != nil {
            depths[0] = nil
        }
        return depths
    }

    /// The bare `>` lines of a leaf's separator as read that open its quotes (`earlyQuoteDepths`) or, first, close the
    /// previous leaf's, written for those quotes, by line. A leaf given other prefixes (`keepsClosing`) takes plain
    /// blank lines for the previous leaf's, as a separator written afresh would.
    func bareQuoteLines(_ lines: [Line], containers: ContainerPath, shared: Int, open: Int, keepsClosing: Bool) -> [Int: [UInt8]] {
        var written = earlyQuoteDepths(lines, containers: containers, shared: shared, open: open)
            .mapValues { ContainerPrefixes.blankLine(containers, depth: $0) }
        guard keepsClosing, let previous else {
            return written
        }
        let late = { (line: Line) in line.text.count(where: { $0 == UInt8(ascii: ">") }) - open }
        var (limit, end) = (previous.containers.frames.dropFirst(shared).prefix { $0.listItem == nil }.count, 0)
        while end < lines.count, written[end] == nil, case let depth = late(lines[end]), depth > 0, depth <= limit,
              Self.isBlankLine(lines[end]) {
            limit = depth
            end += 1
        }
        // A quote of the leaf's own right after them would read as more of the previous leaf's (its opening line was
        // left by a deleted or merged block): a line with no more `>`s than stay open has to end those first.
        let opensQuote = containers.depth > shared && containers.frames[shared].listItem == nil
        guard !opensQuote || end < lines.count && late(lines[end]) <= 0 else {
            return written
        }
        for index in 0..<end {
            written[index] = ContainerPrefixes.blankLine(previous.containers, depth: shared + late(lines[index]))
        }
        return written
    }

    /// Whether a separator read from `start` can close the previous leaf's quotes (`bareQuoteLines`): only right
    /// after the leaf it followed in the file, or one written afresh. A fence or HTML block copied as read can run on to
    /// its quote's end, and would take the lines in.
    func keepsClosingQuotes(from start: Int) -> Bool {
        sourceEnd == start || previousInDocument.map { Self.sourceLines(of: $0) == nil } ?? false
    }

    /// The items `shared..<opening` by the marker line each sits on, a line ending at each item that opens on a line of
    /// its own.
    static func markerLineItems(_ containers: ContainerPath, from shared: Int, to opening: Int) -> [ClosedRange<Int>] {
        var (lines, start) = ([ClosedRange<Int>](), shared)
        for index in shared..<opening {
            if case .listItem(let item) = containers.frames[index], item.opensOnOwnLine {
                lines.append(start...index)
                start = index + 1
            }
        }
        return lines
    }

    /// The first line written for a leaf of `kind` whose body's first line holds `body`: whether no text follows its
    /// markers (a task's box isn't text), and the containers whose items from `opening` on open on it. That's the first
    /// marker on a line of its own (`ownLineMarker`) when there is one, which holds no text after it. A divider's line,
    /// picked once what's before it is written, is never blank.
    static func firstWrittenLine(
        kind: LeafKind,
        containers: ContainerPath,
        opening: Int,
        body: [UInt8]
    ) -> (blank: Bool, containers: ContainerPath) {
        guard let item = ownLineMarker(kind: kind, firstLine: body, containers: containers, opening: opening) else {
            return (kind != .thematicBreak && body.allSatisfy { $0 == 32 || $0 == 9 }, containers)
        }
        return (true, ContainerPath(Array(containers.frames.prefix(item + 1))))
    }

    /// The frame the first line of a leaf of `kind`, whose body's first line holds `firstLine`, opens from: past the items
    /// whose markers get lines of their own (`ownLineMarker`).
    static func bodyOpening(kind: LeafKind, firstLine: [UInt8], containers: ContainerPath, opening: Int) -> Int {
        var opening = opening
        while let item = ownLineMarker(kind: kind, firstLine: firstLine, containers: containers, opening: opening) {
            opening = item + 1
        }
        return opening
    }

    /// The item frame, at or after `opening`, whose marker needs a line of its own before a leaf of `kind` whose body's
    /// first line holds `firstLine`. Before an HTML or raw block starting indented, every item's: a marker would take
    /// that indent, the block's own text, for the spaces after it. Otherwise the first task item's, unless a paragraph
    /// (or an empty item) right inside it follows; and before that, the first item opening on the same line. Items open
    /// in order, so the next call settles the one after. A link's definition opening as a footnote's (`[^1]: /u`), which
    /// is one only after the box, stays on its line: on a line of its own it would open a note. But not one holding
    /// `[x]`, which checks the box for cmark-gfm wherever it is on the marker's line (`BlockWalker.taskBox`).
    private static func ownLineMarker(kind: LeafKind, firstLine: [UInt8], containers: ContainerPath, opening: Int) -> Int? {
        if firstLine.first == 32 || firstLine.first == 9, kind == .htmlBlock || kind.isRaw {
            return containers.frames.indices.dropFirst(opening).first { containers.frames[$0].listItem != nil }
        }
        guard let task = containers.frames.indices.dropFirst(opening).first(where: { index in
            if case .listItem(let item) = containers.frames[index] {
                return item.task != nil
            }
            return false
        }) else {
            return nil
        }
        guard task == opening else {
            // A task item is never in a quote, so what opens before it is an item.
            return opening
        }
        let followsBox = kind == .paragraph || kind == .empty || kind == .raw(.referenceDefinition) && staysOnBoxLine(firstLine)
        return followsBox && task == containers.depth - 1 ? nil : task
    }

    /// Whether a link's definition whose first line is `line` stays on its task's box's line (`ownLineMarker`).
    private static func staysOnBoxLine(_ line: [UInt8]) -> Bool {
        let checks: [[UInt8]] = [Array("[x]".utf8), Array("[X]".utf8)]
        return BlockWalker.startsFootnoteDefinition(line) && !line.indices.contains { index in
            checks.contains { line[index...].starts(with: $0) }
        }
    }

    /// `containers` with the items in `range` marked as opening on a line of their own, or not, noting each changed for
    /// the item's later leaves (`withItemChanges`); the same path when none changes, so it stays identical to the one
    /// the leaf was given.
    private mutating func marking(_ containers: ContainerPath, ownLine: Bool, in range: Range<Int>) -> ContainerPath {
        var frames = containers.frames
        var changed = false
        for index in range {
            if case .listItem(var item) = frames[index], item.opensOnOwnLine != ownLine {
                item.opensOnOwnLine = ownLine
                frames[index] = .listItem(item)
                itemChanges[item.itemID, default: ItemChange()].ownLine = ownLine
                changed = true
            }
        }
        return changed ? ContainerPath(frames) : containers
    }
}

/// The path `Writer.withItemChanges` last took, what it became, and whether a text column in it moved.
struct ChangedPath {
    let read: ContainerPath
    let written: ContainerPath
    let moved: Bool
}

/// How a save writes an item otherwise than its frame says, for every leaf of the item (`Writer.withItemChanges`).
struct ItemChange {
    /// Whether its marker sits on a line of its own.
    var ownLine: Bool?
    /// The text column its marker, alone on its line, sets, where that isn't the frame's (`Writer.ownMarkerLine`).
    var contentIndent: Int?
}

private extension LeafKind {
    var isRaw: Bool {
        if case .raw = self {
            return true
        }
        return false
    }
}
