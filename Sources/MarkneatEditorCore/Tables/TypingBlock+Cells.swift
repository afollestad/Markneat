import MarkneatKit

/// A table row's text: its cells are paragraphs of one storage, each ended by a `cellEnd` break
/// (`BlockRenderer+Tables.swift`). Those breaks are the row's structure, so the caret never goes past the last one,
/// nothing typed or deleted takes one away, and text typed in a cell keeps that cell's paragraph style (its column).
extension TypingBlock {
    /// `range` kept short of the last cell's break, which ends the row's text: past it there's no cell.
    package func cellSelection(_ range: NSRange) -> NSRange {
        guard let storage = blockStorage, storage.length > 0 else {
            return range
        }
        let limit = storage.length - 1
        let location = min(range.location, limit)
        return NSRange(location: location, length: max(min(NSMaxRange(range), limit) - location, 0))
    }

    /// An edit of `range` that takes in a cell's break, done so the breaks stay: returns whether `range` took one, and
    /// so whether it was handled here. Over a selection, text replacing it goes into the first cell it holds text of (as
    /// typing over a cell selected with its break keeps the cell), what's selected of the others going, and a replacement that
    /// keeps the breaks (Make Upper Case across cells) changes each cell's part in place. From a caret, a deletion takes
    /// what it reaches of the caret's cell (⌥⌫ over a cell's opening space or punctuation, which AppKit takes on into the
    /// cell before); anything else would take text from one cell into another (⌃T at a cell's start), and does nothing.
    package func spliceCells(_ range: NSRange, with replacement: String) -> Bool {
        guard tableLook != nil, let storage = blockStorage, range.length > 0 else {
            return false
        }
        let breaks = BlockRenderer.cellEnds(in: storage).filter { NSLocationInRange($0, range) }
        guard !breaks.isEmpty else {
            return false
        }
        guard textSelection.length > 0 else {
            if replacement.isEmpty, let cell = cell(at: textSelection.location) {
                deleteInCell(NSIntersectionRange(range, cell.range), for: range)
            }
            return true
        }
        // AppKit can ask again about the same edit (`shouldChangeText(inRanges:replacementStrings:)`), by then done.
        typing.splicedEdit = (range, replacement)
        // No composition's attributes (one cancelled before keeps them) go on what goes in (`settleEdit`).
        if !isUnmarking {
            typing.compositionAttributes = nil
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
        if !resumesEmptiedComposition(at: range.location) {
            engine?.editWillBegin(in: self)
        }
        storage.beginEditing()
        // As typing over each part would carry (`typingAttributes(replacing:)`): the spans it lies inside, its cell's style.
        let attributes = segments.map { typingAttributes(replacing: $0) }
        for (segment, (part, carried)) in zip(segments, zip(parts, attributes)).reversed() {
            storage.replaceCharacters(in: segment, with: NSAttributedString(string: part, attributes: carried))
        }
        storage.endEditing()
        let shift = zip(segments, parts).prefix(target).reduce(0) { $0 + ($1.1 as NSString).length - $1.0.length }
        let inserted = NSRange(location: segments[target].location + shift, length: (parts[target] as NSString).length)
        typing.pendingInsertion = inserted
        typing.pendingRemoval = segments[target].length
        selectText(NSRange(location: NSMaxRange(inserted), length: 0))
        didChangeText()
        return true
    }

    /// Deletes `range`, inside one cell, for the deletion of `asked` from the caret.
    private func deleteInCell(_ range: NSRange, for asked: NSRange) {
        guard range.length > 0, let storage = blockStorage else {
            return
        }
        typing.splicedEdit = (asked, "")
        if !isUnmarking {
            typing.compositionAttributes = nil
        }
        engine?.editWillBegin(in: self)
        storage.replaceCharacters(in: range, with: "")
        typing.pendingInsertion = NSRange(location: range.location, length: 0)
        typing.pendingRemoval = range.length
        selectText(NSRange(location: range.location, length: 0))
        didChangeText()
    }

    /// A transformation of each cell's part (Make Upper Case across cells): each run's characters change in place,
    /// keeping that run's own styles, links, and images. A part whose length changes (`ß` to `SS`) changes whole when
    /// it's one run; otherwise which run the new characters belong to is unknown, and nothing changes.
    private func transformCells(_ segments: [NSRange], into lines: [String]) -> Bool {
        guard let storage = blockStorage else {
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
        engine?.editWillBegin(in: self)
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
        typing.pendingInsertion = nil
        selectText(NSRange(location: end ?? textSelection.location, length: 0))
        didChangeText()
        return true
    }

    /// Whether `range` takes in a cell's break: a selection across cells, which dragging can't move as one piece.
    package func crossesCells(_ range: NSRange) -> Bool {
        guard tableLook != nil, let storage = blockStorage, range.length > 0 else {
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
        if let storage = blockStorage, storage.length > 0 {
            let style = storage.attribute(.paragraphStyle, at: min(max(location, 0), storage.length - 1), effectiveRange: nil)
            attributes[.paragraphStyle] = style
        }
        return attributes
    }
}
