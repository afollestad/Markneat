import AppKit
import MarkneatKit

/// A table row's text view: its cells are paragraphs of one storage, each ended by a `cellEnd` break
/// (`BlockRenderer+Tables.swift`). Those breaks are the row's structure, so the caret never goes past the last one,
/// nothing typed or deleted takes one away, and text typed in a cell keeps that cell's paragraph style (its column).
extension TextBlockView {
    /// The characters of each cell's text, without its break.
    var cellRanges: [NSRange] {
        guard let storage = textStorage else {
            return []
        }
        var start = 0
        return BlockRenderer.cellEnds(in: storage).map { end in
            defer { start = end + 1 }
            return NSRange(location: start, length: end - start)
        }
    }

    /// The cell holding `location`, which a cell's end (just before its break) belongs to; `nil` outside a table row.
    func cell(at location: Int) -> (column: Int, range: NSRange)? {
        guard tableLook != nil else {
            return nil
        }
        let ranges = cellRanges
        for (column, range) in ranges.enumerated() where location <= NSMaxRange(range) {
            return (column, range)
        }
        return ranges.last.map { (ranges.count - 1, $0) }
    }

    /// `range` kept short of the last cell's break, which ends the row's text: past it there's no cell.
    func cellSelection(_ range: NSRange) -> NSRange {
        guard let storage = textStorage, storage.length > 0 else {
            return range
        }
        let limit = storage.length - 1
        let location = min(range.location, limit)
        return NSRange(location: location, length: max(min(NSMaxRange(range), limit) - location, 0))
    }

    /// An edit of `range` that takes in a cell's break, done so the breaks stay: returns whether `range` took one, and
    /// so whether it was handled here. Over a selection, text replacing it goes into the first cell it holds text of (as
    /// typing over a triple-clicked cell keeps the cell), what's selected of the others going, and a replacement that
    /// keeps the breaks (Make Upper Case across cells) changes each cell's part in place. From a caret it does nothing:
    /// Backspace at a cell's start, ⌥⌫ or ⌃T there, would take text from one cell into another.
    func spliceCells(_ range: NSRange, with replacement: String) -> Bool {
        guard tableLook != nil, let storage = textStorage, range.length > 0 else {
            return false
        }
        let breaks = BlockRenderer.cellEnds(in: storage).filter { NSLocationInRange($0, range) }
        guard !breaks.isEmpty else {
            return false
        }
        // From a caret (⌥⌫, ⌃T), an edit across a break moves text between cells.
        guard selectedRange().length > 0 else {
            return true
        }
        // AppKit can ask again about the same edit (`shouldChangeText(inRanges:replacementStrings:)`), by then done.
        splicedEdit = (range, replacement)
        // No composition's attributes (one cancelled before keeps them) go on what goes in (`didChangeText`).
        if !isUnmarking {
            compositionAttributes = nil
        }
        // What `range` holds of each cell, between the breaks.
        var segments: [NSRange] = []
        var start = range.location
        for end in breaks {
            segments.append(NSRange(location: start, length: end - start))
            start = end + 1
        }
        segments.append(NSRange(location: start, length: NSMaxRange(range) - start))
        let lines = replacement.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: CharacterSet(charactersIn: "\n\r\u{2029}"))
        if lines.count > 1 {
            guard lines.count == segments.count else {
                return true
            }
            return transformCells(segments, into: lines)
        }
        var parts = Array(repeating: "", count: segments.count)
        let target = segments.firstIndex { $0.length > 0 } ?? 0
        parts[target] = replacement
        list?.editWillBegin(in: self)
        storage.beginEditing()
        // As typing over each part would carry (`typingAttributes(replacing:)`): the spans it lies inside, its cell's style.
        let attributes = segments.map { typingAttributes(replacing: $0) }
        for (segment, (part, carried)) in zip(segments, zip(parts, attributes)).reversed() {
            storage.replaceCharacters(in: segment, with: NSAttributedString(string: part, attributes: carried))
        }
        storage.endEditing()
        let shift = zip(segments, parts).prefix(target).reduce(0) { $0 + ($1.1 as NSString).length - $1.0.length }
        let inserted = NSRange(location: segments[target].location + shift, length: (parts[target] as NSString).length)
        pendingInsertion = inserted
        pendingRemoval = segments[target].length
        setSelectedRange(NSRange(location: NSMaxRange(inserted), length: 0))
        didChangeText()
        return true
    }

    /// A transformation of each cell's part (Make Upper Case across cells): each run's characters change in place,
    /// keeping that run's own styles, links, and images. A part whose length changes (`ß` to `SS`) changes whole when
    /// it's one run; otherwise which run the new characters belong to is unknown, and nothing changes.
    private func transformCells(_ segments: [NSRange], into lines: [String]) -> Bool {
        guard let storage = textStorage else {
            return true
        }
        let runs = segments.map { segment in
            var runs: [NSRange] = []
            storage.enumerateAttributes(in: segment) { _, run, _ in
                runs.append(run)
            }
            return runs
        }
        let fits = zip(zip(segments, lines), runs).allSatisfy { pair, runs in
            pair.0.length == (pair.1 as NSString).length || runs.count <= 1
        }
        guard fits else {
            return true
        }
        list?.editWillBegin(in: self)
        storage.beginEditing()
        var end: Int?
        for ((segment, line), runs) in zip(zip(segments, lines), runs).reversed() {
            let text = line as NSString
            // A plain string takes the attributes of the run it replaces.
            if segment.length != text.length {
                storage.replaceCharacters(in: segment, with: line)
            } else {
                for run in runs.reversed() {
                    let part = text.substring(with: NSRange(location: run.location - segment.location, length: run.length))
                    storage.replaceCharacters(in: run, with: part)
                }
            }
            // The caret goes after the last part, shifted by every part before it that changed length.
            end = end.map { $0 + text.length - segment.length } ?? segment.location + text.length
        }
        storage.endEditing()
        pendingInsertion = nil
        setSelectedRange(NSRange(location: end ?? selectedRange().location, length: 0))
        didChangeText()
        return true
    }

    /// Whether `range` takes in a cell's break: a selection across cells, which dragging can't move as one piece.
    func crossesCells(_ range: NSRange) -> Bool {
        guard tableLook != nil, let storage = textStorage, range.length > 0 else {
            return false
        }
        return BlockRenderer.cellEnds(in: storage).contains { NSLocationInRange($0, range) }
    }

    /// What text typed at `location` carries in a row: the attributes there, never a cell's break, and that cell's own
    /// paragraph style, which a run's first character would otherwise give the whole cell (TextKit takes a paragraph's
    /// style from its first character), moving it to another column.
    func cellTypingAttributes(at location: Int, base: [NSAttributedString.Key: Any]? = nil) -> [NSAttributedString.Key: Any] {
        var attributes = base ?? typingAttributes
        attributes[SemanticAttributes.cellEnd] = nil
        if let storage = textStorage, storage.length > 0 {
            let style = storage.attribute(.paragraphStyle, at: min(max(location, 0), storage.length - 1), effectiveRange: nil)
            attributes[.paragraphStyle] = style
        }
        return attributes
    }

    /// The line fragments of cell `column` (in the view), first and last.
    func cellLines(_ column: Int) -> (first: NSRect, last: NSRect)? {
        let ranges = cellRanges
        guard ranges.indices.contains(column), let layoutManager else {
            return nil
        }
        let range = ranges[column]
        // An empty cell's one line is its break's.
        let firstGlyph = layoutManager.glyphIndexForCharacter(at: range.location)
        let lastGlyph = layoutManager.glyphIndexForCharacter(at: NSMaxRange(range))
        let origin = textContainerOrigin
        let first = layoutManager.lineFragmentRect(forGlyphAt: firstGlyph, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
        let last = layoutManager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
        return (first, last)
    }

    /// The column under `position`, a horizontal place in the view.
    func column(atX position: CGFloat) -> Int {
        tableLook?.layout.column(at: position - textContainerOrigin.x) ?? 0
    }

    /// A table's header row is filled, behind its text.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let tableLook, tableLook.isHeader else {
            return
        }
        NSColor.quaternarySystemFill.setFill()
        NSRect(x: 0, y: 0, width: tableLook.layout.width, height: bounds.height).fill()
    }

    /// A table row's grid: its top edge and every column's sides (and the table's bottom edge, in its last row), as one
    /// fill, so a translucent color doesn't darken where lines cross.
    func drawTableGrid() {
        guard let tableLook else {
            return
        }
        let width = tableLook.layout.width
        let grid = NSBezierPath()
        grid.windingRule = .nonZero
        grid.appendRect(NSRect(x: 0, y: 0, width: width, height: 1))
        if isLastTableRow {
            grid.appendRect(NSRect(x: 0, y: bounds.height - 1, width: width, height: 1))
        }
        for edge in tableLook.layout.edges {
            grid.appendRect(NSRect(x: min(max(edge - 0.5, 0), width - 1), y: 0, width: 1, height: bounds.height))
        }
        NSColor.separatorColor.setFill()
        grid.fill()
    }

    /// A table row's Table ▸ submenu: Format ▸ Table's commands (`TableCommand`), which have no shortcuts.
    static func tableMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Table", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Table")
        let groups: [[TableCommand]] = [
            [.addRowAbove, .addRowBelow, .deleteRow], [.addColumnBefore, .addColumnAfter, .deleteColumn], [.alignLeft, .alignCenter, .alignRight],
            [.deleteTable]
        ]
        for (index, group) in groups.enumerated() {
            if index > 0 {
                submenu.addItem(.separator())
            }
            for command in group {
                let entry = NSMenuItem(title: command.title, action: #selector(tableCommand(_:)), keyEquivalent: "")
                entry.tag = EditorCommandTag.of(command)
                submenu.addItem(entry)
            }
        }
        item.submenu = submenu
        return item
    }
}
