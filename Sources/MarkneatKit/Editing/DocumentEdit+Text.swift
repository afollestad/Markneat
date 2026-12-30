import Foundation

/// Replacing text inside one leaf, as Find's Replace does: the replacement takes the styles of the text it replaces.
extension MarkdownDocument {
    /// Replaces `range` of leaf `index`'s display text (`PlainTextProjection`) with `string`. Returns whether it could: a
    /// range across a table row's cells, or in a leaf with no text, is left alone. Can change other leaves' containers,
    /// as the lists around the paragraph settle (`settleLists(around:)`).
    @discardableResult
    public mutating func replaceText(in range: Range<Int>, ofLeaf index: Int, with string: String) -> Bool {
        replaceText([(range, string)], ofLeaf: index) == 1
    }

    /// `replaceText(in:ofLeaf:with:)` for several ranges of leaf `index`'s display text, none overlapping, each counted
    /// in the text before any is replaced: the leaf is read and written once, not once a range, and a code block's text
    /// copied once. Returns how many it replaced.
    @discardableResult
    public mutating func replaceText(_ edits: [(range: Range<Int>, string: String)], ofLeaf index: Int) -> Int {
        let leaf = leaves[index]
        let kept = keptContent(of: leaf)
        let original = kept?.content ?? content(at: index)
        // The last first, so each range still counts in the text before it.
        let edits = edits.filter { Self.canReplace($0.range, in: original) }.sorted { $0.range.lowerBound > $1.range.lowerBound }
        let content: LeafContent
        switch original {
        case .inline(let inline):
            content = .inline(inline.replacing(edits))
        case .text(let text):
            content = .text(text.replacingUTF16(edits.reversed()))
        case .cells(var cells):
            for edit in edits {
                // The cells before the one replaced in are as they were, so it's found where it was.
                if let (cell, start) = Self.cell(holding: edit.range, in: cells) {
                    cells[cell] = cells[cell].replacing((edit.range.lowerBound - start)..<(edit.range.upperBound - start), with: edit.string)
                }
            }
            content = .cells(cells)
        case .none:
            return 0
        }
        guard !edits.isEmpty else {
            return 0
        }
        // Counted from what it was only where that counts `original`: a parse's count is of the source, which can be short.
        let counted = if case .edited = leaf.body { leaf.summary } else { kept?.summary }
        let summary = if let counted, let edit = edits.first, edits.count == 1 {
            Self.summary(counted, of: original, replacing: edit.range, with: edit.string, giving: content)
        } else {
            LeafSummary?.none
        }
        replaceContent(at: index, with: content, keepingPrefixes: true, summary: summary)
        // An empty paragraph between two items of a list given text parts it, and one emptied joins what it parted.
        if case .inline(let before) = original, case .inline(let after) = content, before.showsNothing || after.showsNothing {
            settleLists(around: index)
        }
        return edits.count
    }

    /// Whether `replaceText(in:ofLeaf:with:)` would replace `range`: asked before committing, so a replacement it would
    /// leave alone neither marks the file edited nor leaves an undo step.
    public func canReplaceText(in range: Range<Int>, ofLeaf index: Int) -> Bool {
        canReplaceText(in: [range], ofLeaf: index) == [true]
    }

    /// `canReplaceText(in:ofLeaf:)` for each of `ranges`, the leaf read once.
    public func canReplaceText(in ranges: [Range<Int>], ofLeaf index: Int) -> [Bool] {
        let content = content(at: index)
        return ranges.map { Self.canReplace($0, in: content) }
    }

    /// Whether `range` of `content`'s display text can be replaced: within its text, and within one cell of a table
    /// row's.
    private static func canReplace(_ range: Range<Int>, in content: LeafContent) -> Bool {
        guard range.lowerBound >= 0, range.upperBound <= content.length else {
            return false
        }
        switch content {
        case .inline, .text:
            return true
        case .cells(let cells):
            return cell(holding: range, in: cells) != nil
        case .none:
            return false
        }
    }

    /// The cell whose text holds all of `range` of a row's display text, and where its text starts.
    private static func cell(holding range: Range<Int>, in cells: [InlineContent]) -> (Int, Int)? {
        let separator = PlainTextProjection.cellSeparator.utf16.count
        var start = 0
        for (cell, inline) in cells.enumerated() {
            let end = start + inline.length
            if range.lowerBound >= start, range.upperBound <= end {
                return (cell, start)
            }
            start = end + separator
        }
        return nil
    }
}

extension InlineContent {
    /// This content with `range` of its text replaced by `string`. A style covering the whole range covers the
    /// replacement too, as text typed over a selection inside it would; origins the range touches are dropped, since
    /// their source no longer reads as the text. An autolink the replacement reaches follows it
    /// (`followingAutolinks(typed:replacing:)`), taking only what the replacement changed for its edit
    /// (`changedPart(of:replacedWith:)`). Any other link keeps its destination.
    public func replacing(_ range: Range<Int>, with string: String) -> InlineContent {
        let replacement = Array(string.utf16)
        let delta = replacement.count - range.count
        func shifted(_ range: Range<Int>) -> Range<Int> {
            (range.lowerBound + delta)..<(range.upperBound + delta)
        }
        let (changed, typed) = changedPart(of: range, replacedWith: replacement)
        // In place, past what the edit leaves as it was: a 10 MB paragraph holds some 100,000 spans.
        let untouched = min(range.lowerBound, changed.lowerBound)
        let moved = max(range.upperBound, changed.upperBound)
        var spans = spans
        var gone: [Int] = []
        spans.withUnsafeMutableBufferPointer { spans in
            for number in spans.indices where spans[number].range.upperBound > untouched {
                // By its range alone: taking each span out whole would retain and release its style.
                if spans[number].range.lowerBound >= moved {
                    spans[number].range = shifted(spans[number].range)
                    continue
                }
                let span = spans[number]
                let isAutolink = if case .link(let link) = span.style { link.form == .autolink } else { false }
                let (edited, count) = isAutolink ? (changed, typed.count) : (range, replacement.count)
                if let kept = Self.span(span, after: edited, becomes: count, delta: delta) {
                    spans[number].range = kept.range
                } else {
                    gone.append(number)
                }
            }
        }
        spans.removeAll(atSortedOffsets: gone)
        var origins = origins
        gone = []
        origins.withUnsafeMutableBufferPointer { origins in
            for number in origins.indices where origins[number].displayRange.upperBound > range.lowerBound {
                if origins[number].displayRange.lowerBound >= range.upperBound {
                    origins[number].displayRange = shifted(origins[number].displayRange)
                } else {
                    gone.append(number)
                }
            }
        }
        origins.removeAll(atSortedOffsets: gone)
        return InlineContent(text: text.replacingUTF16([(range, string)]), spans: spans, origins: origins)
            .followingAutolinks(typed: typed, replacing: changed.count)
    }

    /// What replacing `range` of `original` with `replacement` changes, as autolinks take it (`changed`, of `original`)
    /// and where that lies afterwards (`typed`): less what it retypes at either end as it was, in whole characters (emoji
    /// mostly share their first half). Text put in inside an autolink the replacement runs past may as well have gone in
    /// at its start, where it ends as the link begins (`Visit here: https://x.com` for `Visit https://x.com`): there, it's
    /// no more of the link. (The text kept first runs as far as it can, so it never could have gone in at the link's
    /// end instead.) Where it can't, it's the whole replacement, as other styles take it.
    private func changedPart(of range: Range<Int>, replacedWith replacement: [UInt16]) -> (Range<Int>, Range<Int>) {
        let replaced = text.utf16Units(in: range)
        var kept = zip(replaced, replacement).prefix { $0 == $1 }.count
        if kept > 0, UTF16.isLeadSurrogate(replaced[kept - 1]) {
            kept -= 1
        }
        var keptAfter = zip(replaced.dropFirst(kept).reversed(), replacement.dropFirst(kept).reversed()).prefix { $0 == $1 }.count
        if keptAfter > 0, UTF16.isTrailSurrogate(replaced[range.count - keptAfter]) {
            keptAfter -= 1
        }
        let changed = (range.lowerBound + kept)..<(range.upperBound - keptAfter)
        let count = replacement.count - kept - keptAfter
        guard changed.isEmpty, let link = spans.indices.first(where: { number in
            let around = spans[number].range
            guard around.contains(changed.lowerBound), changed.lowerBound > around.lowerBound,
                  range.lowerBound < around.lowerBound || range.upperBound > around.upperBound,
                  case .link(let link) = spans[number].style else {
                return false
            }
            return link.form == .autolink
        }).map({ spans[$0].range }) else {
            return (changed, changed.lowerBound..<(changed.lowerBound + count))
        }
        let inserted = replacement[kept..<(kept + count)]
        if inserted.reversed().starts(with: text.utf16Units(in: link.lowerBound..<changed.lowerBound).reversed()) {
            return (link.lowerBound..<link.lowerBound, link.lowerBound..<(link.lowerBound + count))
        }
        return (range, range.lowerBound..<(range.lowerBound + replacement.count))
    }

    /// `span` once `range` of the text is replaced with `count` characters (the text's length changing by `delta`):
    /// inside the range, it goes with the text; partly inside, the part that remains stays, without the replacement.
    static func span(_ span: InlineSpan, after range: Range<Int>, becomes count: Int, delta: Int) -> InlineSpan? {
        let (lower, upper) = (span.range.lowerBound, span.range.upperBound)
        if upper <= range.lowerBound {
            return span
        }
        if lower >= range.upperBound {
            return InlineSpan((lower + delta)..<(upper + delta), span.style)
        }
        if lower <= range.lowerBound, upper >= range.upperBound {
            return span.style.stretches ? InlineSpan(lower..<(upper + delta), span.style) : nil
        }
        guard span.style.stretches, lower < range.lowerBound || upper > range.upperBound else {
            return nil
        }
        if lower < range.lowerBound {
            return InlineSpan(lower..<range.lowerBound, span.style)
        }
        return InlineSpan((range.lowerBound + count)..<(upper + delta), span.style)
    }
}

extension InlineStyle {
    /// Styles that stretch over text replacing some of theirs; breaks, images and footnote markers are one character each
    /// and go with it.
    var stretches: Bool {
        switch self {
        case .strong, .emphasis, .strikethrough, .code, .underline, .link, .raw:
            true
        case .image, .footnoteReference, .softBreak, .hardBreak:
            false
        }
    }
}

/// Replacing text that can run across leaves, as text typed over a selection would: what Writing Tools and assistive
/// apps (VoiceOver's text insertion) hand the editor as plain strings with line breaks in them.
extension MarkdownDocument {
    /// Replaces the text from `start` to `end` with `string`, keeping the display offsets exactly as `string` lays them
    /// out (a break for each line feed), so a caller tracking offsets across the leaves (`DocumentText`) can go on
    /// replacing. A U+2028 becomes a hard break.
    ///
    /// Where `string` has a line for each leaf the range touches, each line replaces its own leaf's part, and the leaves
    /// keep their kinds and containers. Otherwise it goes in as typed over the selection: the ends join, the first's kind
    /// winning (`delete(from:to:)`), and each line feed splits the block as Return does. Returns where the inserted text
    /// ends, or `nil`, leaving the document as it was, where a leaf on the way holds no inline text, or a U+2028 would
    /// land inside raw HTML.
    ///
    /// Without `keepingOffsets` (a caller that goes on from the caret returned), a line feed at the end of a list item
    /// that holds nested blocks starts the new item after them, as Return does there, rather than refusing the text;
    /// unless the range ended in other items, whose rest would be left behind it (the caller can delete the range first,
    /// then insert).
    @discardableResult
    public mutating func replaceText(
        from start: DocumentPosition, to end: DocumentPosition, with string: String, keepingOffsets: Bool = true
    ) -> DocumentPosition? {
        let (start, end) = (min(start, end), max(start, end))
        guard start.index >= 0, end.index < leaves.count, (start.index...end.index).allSatisfy(takesTypedText) else {
            return nil
        }
        var edited = self
        let lines = string.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.count == end.index - start.index + 1 {
            for (number, line) in lines.enumerated() {
                let index = start.index + number
                let lower = number == 0 ? start.offset : 0
                let upper = index == end.index ? end.offset : edited.content(at: index).length
                guard lower <= upper, edited.replaceLine(lower..<upper, ofLeaf: index, with: line) else {
                    return nil
                }
            }
            self = edited
            return DocumentPosition(index: end.index, offset: (lines.count == 1 ? start.offset : 0) + (lines.last ?? "").utf16.count)
        }
        // An empty item or quote at the start is text to join onto, as typing into it would make it; left empty, the
        // deletion would take it whole, with the break the offsets count.
        if edited.leaves[start.index].kind == .empty {
            edited.changeKind(at: start.index, to: .paragraph)
        }
        var ended: ContainerPath?
        var caret = edited.delete(from: start, to: end, whole: [], settling: .byCaller, ended: &ended)
        for (number, line) in lines.enumerated() {
            if number > 0 {
                // The next part goes right after this one, or the text no longer reads as `string` lays it out. Not past
                // what's left of the items the end was in, which waits to follow the last line (`settleItems`).
                guard let next = edited.split(at: caret), next == caret.index + 1 || (!keepingOffsets && ended == nil) else {
                    return nil
                }
                caret = DocumentPosition(index: next, offset: 0)
            }
            guard caret.index < edited.leaves.count, edited.takesTypedText(caret.index),
                  edited.replaceLine(caret.offset..<caret.offset, ofLeaf: caret.index, with: line) else {
                return nil
            }
            caret.offset += line.utf16.count
        }
        // What's left of the items the end was in follows the last line; then lists the deleted blocks stood between
        // join, at the first line and after the last.
        if let ended {
            edited.settleItems(of: ended, joinedInto: caret.index)
        }
        edited.joinLists(meetingAt: start.index)
        edited.joinAdjacentLists(at: caret.index + 1)
        self = edited
        return caret
    }

    /// Whether leaf `index` holds inline text that typing goes into, or is an empty block (an empty item or quote) that
    /// typing makes a paragraph in its container.
    func takesTypedText(_ index: Int) -> Bool {
        switch leaves[index].kind {
        case .paragraph, .heading, .empty:
            true
        default:
            false
        }
    }

    /// Replaces `range` of leaf `index`'s inline text with `line`, which holds no line feed; a U+2028 in it becomes a
    /// hard break, or is refused (`breaking(_:at:)`).
    private mutating func replaceLine(_ range: Range<Int>, ofLeaf index: Int, with line: String) -> Bool {
        guard !line.isEmpty || !range.isEmpty else {
            return true
        }
        if leaves[index].kind == .empty {
            changeKind(at: index, to: .paragraph)
        }
        guard case .inline(let inline) = content(at: index), range.lowerBound >= 0, range.upperBound <= inline.length else {
            return false
        }
        var replaced = inline.replacing(range, with: line)
        let breaks = line.utf16.enumerated().compactMap { $0.element == 0x2028 ? range.lowerBound + $0.offset : nil }
        if !breaks.isEmpty {
            guard let spans = Self.breaking(replaced.spans, at: breaks) else {
                return false
            }
            replaced.spans = spans
        }
        // Stable, so spans starting together keep the order they had.
        replaced.spans = replaced.spans.enumerated()
            .sorted { ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset) }
            .map(\.element)
        replaceContent(at: index, with: .inline(replaced))
        settleLists(around: index)
        return true
    }

    /// `spans` with a hard break at each of `breaks` (in order), a code span over one cut around it, as the view cuts
    /// one where a line break is typed into it (Markdown reads a line ending in a code span as a space); `nil` where one
    /// lands inside raw HTML, whose source would hold it as written. In one pass, however many breaks.
    private static func breaking(_ spans: [InlineSpan], at breaks: [Int]) -> [InlineSpan]? {
        // The breaks in `range`.
        func within(_ range: Range<Int>) -> ArraySlice<Int> {
            func first(atLeast bound: Int) -> Int {
                var (lower, upper) = (0, breaks.count)
                while lower < upper {
                    let middle = (lower + upper) / 2
                    (lower, upper) = breaks[middle] >= bound ? (lower, middle) : (middle + 1, upper)
                }
                return lower
            }
            return breaks[first(atLeast: range.lowerBound)..<first(atLeast: range.upperBound)]
        }
        guard !spans.contains(where: { $0.style == .raw && !within($0.range).isEmpty }) else {
            return nil
        }
        let cut = spans.flatMap { span -> [InlineSpan] in
            guard case .code = span.style, case let inside = within(span.range), !inside.isEmpty else {
                return [span]
            }
            var (pieces, lower) = ([InlineSpan](), span.range.lowerBound)
            for offset in inside {
                if offset > lower {
                    pieces.append(InlineSpan(lower..<offset, span.style))
                }
                lower = offset + 1
            }
            if lower < span.range.upperBound {
                pieces.append(InlineSpan(lower..<span.range.upperBound, span.style))
            }
            return pieces
        }
        return cut + breaks.map { InlineSpan($0..<($0 + 1), .hardBreak(.backslash)) }
    }
}

extension MarkdownDocument {
    /// A paragraph at `index` written as blank lines, given content. One that's an item's first writes its marker alone
    /// (as a save writes an emptied item): the block after it in the item has no blank line before it, as one would have
    /// ended the item, and is placed under text now (`predecessorChanged`). A file read as it was never has a block in an
    /// item right after an empty first paragraph of its own, so nothing else changes; one emptied by an edit since keeps
    /// what the file had.
    ///
    /// Any other paragraph written as blank lines is one a save kept: in a tight item, its lines stood for one between it
    /// and the block after it (`separateFromText`).
    mutating func separateFromEmptiedItem(after index: Int) {
        let next = index + 1
        guard next < leaves.count else {
            return
        }
        guard let item = itemOpened(at: index) else {
            separateFromText(after: index)
            return
        }
        let depth = leaves[index].containers.depth
        guard leaves[next].containers.frames.count >= depth, leaves[next].containers.frames[depth - 1].id == item.itemID else {
            return
        }
        predecessorChanged(at: next)
    }

    /// The separators on either side of the leaf at `index`, now another kind: a heading turned paragraph would run into
    /// a paragraph next to it unless something separates them.
    mutating func kindChanged(at index: Int) {
        separatorMayChange(at: index)
        // Outside a tight item, the save puts a blank line between them.
        if leaves[index].kind == .paragraph, leaves[index].containers.listItem?.isTight == true {
            separateFromText(after: index)
        }
        separatorMayChange(at: index + 1)
    }

    /// The block after the paragraph at `index`, which stood under no text before: with no line of its own between them,
    /// when it would read otherwise under text (`readsOtherwiseUnderText`, `underlinesText`), it's written afresh from its
    /// lines, keeping its separator, so an item gets the blank line it needs there (`needsBlankLineBefore`), and a divider
    /// is spelled `***`. Any other block keeps its bytes.
    mutating func separateFromText(after index: Int) {
        let next = index + 1
        guard next < leaves.count, !separatorHoldsALine(at: next),
              readsOtherwiseUnderText(next, after: index) || underlinesText(next, after: index) else {
            return
        }
        var leaf = leaves[next]
        leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
        leaves[next] = leaf
    }

    /// Whether the leaf at `next`, right under the paragraph at `index` and in every container of it, would read
    /// otherwise under text there: an item opening on its first line that can't interrupt a paragraph, numbered past 1
    /// or empty (`Writer.needsBlankLineBefore`, which then writes the blank line). Anything else but a `---` divider
    /// (`underlinesText`) interrupts the paragraph as written, and is copied as it was: written afresh, its first line
    /// would be spelled anew (`>` as `> `, a tab as spaces, `01.` as `1.`).
    func readsOtherwiseUnderText(_ next: Int, after index: Int) -> Bool {
        let paragraph = leaves[index].containers
        let frames = leaves[next].containers.frames
        guard ContainerPrefixes.sharedDepth(paragraph, leaves[next].containers) == paragraph.depth, paragraph.depth < frames.count,
              case .listItem(let item) = frames[paragraph.depth] else {
            return false
        }
        if case .ordered(_, let number, _) = item.marker, number != 1 {
            return true
        }
        return paragraph.depth == frames.count - 1 && item.task == nil && (leaves[next].kind == .empty || writesBlankLines(leaves[next]))
    }

    /// Whether the divider at `next`, right under the block at `index` and in its containers, would make text there a
    /// heading: a run of `-` alone, not `- - -`.
    func underlinesText(_ next: Int, after index: Int) -> Bool {
        let (containers, below) = (leaves[index].containers, leaves[next].containers)
        guard leaves[next].kind == .thematicBreak, containers.depth == below.depth,
              ContainerPrefixes.sharedDepth(containers, below) == below.depth, let line = writtenLines(of: leaves[next])?.first else {
            return false
        }
        let runs = line.text.split { $0 == 32 || $0 == 9 }
        return runs.count == 1 && runs[0].first == UInt8(ascii: "-")
    }

    /// Whether the separator before the leaf at `index` holds a line break of its own: written so, not left for a save
    /// to pick (`.automatic`).
    func separatorHoldsALine(at index: Int) -> Bool {
        switch leaves[index].trivia {
        case .source(let range):
            source.bytes[range].contains { $0 == 10 || $0 == 13 }
        case .literal(let bytes):
            bytes.contains { $0 == 10 || $0 == 13 }
        case .automatic:
            false
        }
    }
}
