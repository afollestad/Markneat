import Foundation

/// Format ▸'s commands as source mode makes them: edits to the Markdown text itself, each found from the lines it acts
/// on alone, which the editor applies as one undo step. Nil where a command has nothing to do, for the editor to beep.
/// Each reads only the lines it changes, and its `can` check only a few lines at the selection's ends, so the menus never
/// read a large file whole.
///
/// The text is read a line at a time (`SourceLines`), so it can read differently from the parse at a lazy continuation
/// or a list ending around a fence; the rendered view, after the reparse, stays the authority on structure.
public enum SourceCommands {}

/// Bold, Italic, Underline, Strikethrough, and Inline Code: over a selection, put on, or taken off where all of it has
/// it; at a caret, an empty pair to type into, or the run around it taken off.
extension SourceCommands {
    public static func toggle(_ format: InlineFormat, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        let lines = SourceLines(text: text, states: states)
        let selection = selection.location..<NSMaxRange(selection)
        guard !selection.isEmpty else {
            return toggle(format, atCaret: selection.lowerBound, in: lines)
        }
        var parts: [Part] = []
        lines.forEachLine(covering: selection) { line in
            guard line.takesInlines else {
                return
            }
            let inlines = LineInlines(line.units, in: line.prefixes.inlineRange(in: line.units))
            for range in segments(of: line, inlines: inlines, format: format, selection: selection) {
                parts.append(Part(line: line, inlines: inlines, range: range, pieces: apart(range, of: line, inlines: inlines, format: format)))
            }
        }
        guard !parts.isEmpty else {
            return nil
        }
        var builder = SourceEditBuilder()
        // Over another style's delimiter, the format sits on each side apart, so it comes off each side's run.
        let removing = parts.allSatisfy { part in
            has(format, part.range, in: part.inlines) || part.pieces.allSatisfy { has(format, $0, in: part.inlines) }
        }
        for part in parts {
            if removing {
                let ranges = has(format, part.range, in: part.inlines) ? [part.range] : runs(of: format, holding: part.pieces, in: part.inlines)
                for range in ranges {
                    takeOff(format, from: range, of: part.line, inlines: part.inlines, into: &builder)
                }
            } else {
                for piece in part.pieces where !has(format, piece, in: part.inlines) {
                    putOn(format, over: piece, of: part.line, inlines: part.inlines, into: &builder)
                }
            }
        }
        return builder.edit(in: text, selecting: selection)
    }

    /// Whether `toggle` can act: on a line that takes styles, or over a selection reaching into a later line.
    public static func canToggle(_ format: InlineFormat, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> Bool {
        let lines = SourceLines(text: text, states: states)
        let first = lines.line(at: selection.location)
        if selection.length == 0, emptyPair(format, at: selection.location, on: first) != nil {
            return true
        }
        // A selection reaching the next line's start alone (a triple-click's) ends on this one.
        return first.takesInlines || lines.lastLine(of: selection.location..<NSMaxRange(selection)).start != first.start
    }

    /// The empty pair of `format` around the caret, in `line`'s offsets: one a caret format typed, in text, or alone on
    /// its line, where it reads as a break (`****`) or a fence (`~~~~`) until typed into.
    private static func emptyPair(_ format: InlineFormat, at caret: Int, on line: SourceLine) -> Range<Int>? {
        let span = line.prefixes.inlineRange(in: line.units)
        let offset = caret - line.start
        let delimiters = format == .code ? ("`", "`") : InlineSerializer.delimiters(of: format)
        guard let delimiters, span.contains(offset) || offset == span.upperBound else {
            return nil
        }
        let open = Array(delimiters.0.utf16)
        let repeated = open.allSatisfy { $0 == open[0] } ? open[0] : nil
        guard isEmptyPair(open: delimiters.0, close: delimiters.1, at: offset, in: line.units, repeating: repeated) else {
            return nil
        }
        let pair = (offset - open.count)..<(offset + delimiters.1.utf16.count)
        // Opening the line, it reads as a break when alone (`****`) or as a fence with any text after it (`~~~~word`).
        let readsAsBlock = switch line.kind {
        case .prose: pair == span
        case .code: line.state == .normal
        case .frontMatter: false
        }
        let opensLine = pair.lowerBound == span.lowerBound && readsAsBlock
        return line.takesInlines || opensLine ? pair : nil
    }

    /// A run of one line's text the format goes on or comes off.
    private struct Part {
        let line: SourceLine
        let inlines: LineInlines
        let range: Range<Int>
        /// Its runs between the delimiters of other styles it crosses.
        let pieces: [Range<Int>]
    }

    // MARK: Caret

    private static func toggle(_ format: InlineFormat, atCaret caret: Int, in lines: SourceLines) -> SourceEdit? {
        let line = lines.line(at: caret)
        let span = line.prefixes.inlineRange(in: line.units)
        let offset = min(max(caret - line.start, span.lowerBound), span.upperBound)
        let place = line.start + offset
        var builder = SourceEditBuilder()
        if let pair = emptyPair(format, at: caret, on: line) {
            builder.delete((line.start + pair.lowerBound)..<(line.start + pair.upperBound))
            return builder.edit(in: lines.text, selection: (line.start + pair.lowerBound)..<(line.start + pair.lowerBound))
        }
        guard line.takesInlines else {
            return nil
        }
        let inlines = LineInlines(line.units, in: span)
        if format == .code {
            if let code = inlines.codeSpan(containing: offset) {
                unwrap(code, of: line, into: &builder)
                return builder.edit(in: lines.text, selecting: place..<place)
            }
            builder.insert("``", at: place)
            return builder.edit(in: lines.text, selection: (place + 1)..<(place + 1))
        }
        guard let delimiters = InlineSerializer.delimiters(of: format) else {
            return nil
        }
        if inlines.codeSpan(containing: offset) == nil, let pair = inlines.innermost(format, holding: offset..<offset) {
            builder.delete((line.start + pair.open.lowerBound)..<(line.start + pair.open.upperBound))
            builder.delete((line.start + pair.close.lowerBound)..<(line.start + pair.close.upperBound))
            return builder.edit(in: lines.text, selecting: place..<place)
        }
        let touches = [true, false].contains { joinsStars(at: offset, opening: $0, in: line.units, inlines: inlines) }
        let pair = touches ? starlessTags(of: format) ?? delimiters : delimiters
        builder.insert(pair.open + pair.close, at: place)
        let inside = place + pair.open.utf16.count
        return builder.edit(in: lines.text, selection: inside..<inside)
    }

    /// Whether `open` ends at `offset` and `close` starts there, with no more of a delimiter's character on either side:
    /// the pair a caret format typed with nothing in it yet.
    private static func isEmptyPair(open: String, close: String, at offset: Int, in units: [UInt16], repeating character: UInt16?) -> Bool {
        let open = Array(open.utf16)
        let close = Array(close.utf16)
        guard offset >= open.count, offset + close.count <= units.count,
              Array(units[(offset - open.count)..<offset]) == open, Array(units[offset..<(offset + close.count)]) == close else {
            return false
        }
        guard let character else {
            return true
        }
        let before = offset - open.count - 1
        let after = offset + close.count
        return (before < 0 || units[before] != character) && (after >= units.count || units[after] != character)
    }

    // MARK: Selection

    /// The parts of `line` the selection covers that the format goes on: its styled text, trimmed of spaces, apart at a
    /// table row's cells, and, for a format other than code, kept out of code spans.
    private static func segments(of line: SourceLine, inlines: LineInlines, format: InlineFormat, selection: Range<Int>) -> [Range<Int>] {
        let span = line.prefixes.inlineRange(in: line.units)
        let lower = max(selection.lowerBound - line.start, span.lowerBound)
        let upper = min(selection.upperBound - line.start, span.upperBound)
        guard lower < upper else {
            return []
        }
        var pieces: [Range<Int>] = []
        var start = lower
        if isTableRow(line) {
            for pipe in inlines.pipes where pipe >= lower && pipe < upper {
                pieces.append(start..<pipe)
                start = pipe + 1
            }
        }
        pieces.append(start..<upper)
        return pieces.compactMap { piece in
            var range = trimmed(piece, in: line.units)
            if format != .code {
                if let code = inlines.codeSpan(containing: range.lowerBound) {
                    range = min(code.whole.upperBound, range.upperBound)..<range.upperBound
                }
                if let code = inlines.codeSpan(containing: range.upperBound) {
                    range = range.lowerBound..<max(code.whole.lowerBound, range.lowerBound)
                }
                range = trimmed(range, in: line.units)
            }
            return range.isEmpty ? nil : range
        }
    }

    /// A row of a table: a line starting with `|`, as Markneat and most tools write them.
    static func isTableRow(_ line: SourceLine) -> Bool {
        let start = line.prefixes.contentStart
        return start < line.units.count && line.units[start] == 0x7C
    }

    private static func skippingSpaces(from start: Int, in units: [UInt16]) -> Int {
        var index = start
        while index < units.count, LineInlines.isWhitespace(units[index]) {
            index += 1
        }
        return index
    }

    private static func trimmed(_ range: Range<Int>, in units: [UInt16]) -> Range<Int> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, LineInlines.isWhitespace(units[lower]) {
            lower += 1
        }
        while upper > lower, LineInlines.isWhitespace(units[upper - 1]) {
            upper -= 1
        }
        return lower..<upper
    }

    /// `range` cut apart at the delimiters of other styles it crosses, so a pair around each piece stays inside or
    /// outside them: one around both sides would break that style (`**a ⟨b** c⟩` gets Italic as `**a *b*** *c*`).
    private static func apart(_ range: Range<Int>, of line: SourceLine, inlines: LineInlines, format: InlineFormat) -> [Range<Int>] {
        let cuts = inlines.pairs.compactMap { pair -> Range<Int>? in
            guard pair.format != format else {
                return nil
            }
            if pair.open.upperBound <= range.lowerBound, range.lowerBound < pair.close.upperBound, pair.close.upperBound <= range.upperBound {
                return pair.close
            }
            if range.lowerBound <= pair.open.lowerBound, pair.open.lowerBound < range.upperBound, range.upperBound <= pair.close.lowerBound {
                return pair.open
            }
            return nil
        }
        var pieces: [Range<Int>] = []
        var start = range.lowerBound
        for cut in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) + [range.upperBound..<range.upperBound] where cut.lowerBound >= start {
            pieces.append(trimmed(start..<cut.lowerBound, in: line.units))
            start = cut.upperBound
        }
        return pieces.filter { !$0.isEmpty }
    }

    /// The ranges `pieces` cover in each run of `format` that holds one, so a run holding several comes off once.
    private static func runs(of format: InlineFormat, holding pieces: [Range<Int>], in inlines: LineInlines) -> [Range<Int>] {
        var ranges: [Int: Range<Int>] = [:]
        for piece in pieces {
            let run = format == .code
                ? inlines.codeSpan(covering: piece)?.whole.lowerBound
                : inlines.innermost(format, holding: inlines.inside(piece))?.open.lowerBound
            guard let run else {
                continue
            }
            ranges[run] = ranges[run].map { $0.lowerBound..<piece.upperBound } ?? piece
        }
        return ranges.values.sorted { $0.lowerBound < $1.lowerBound }
    }

    private static func has(_ format: InlineFormat, _ range: Range<Int>, in inlines: LineInlines) -> Bool {
        if format == .code {
            return inlines.codeSpan(covering: range) != nil
        }
        return inlines.innermost(format, holding: inlines.inside(range)) != nil
    }

    private static func takeOff(
        _ format: InlineFormat, from range: Range<Int>, of line: SourceLine, inlines: LineInlines, into builder: inout SourceEditBuilder
    ) {
        let base = line.start
        if format == .code {
            guard let code = inlines.codeSpan(covering: range) else {
                return
            }
            unwrap(code, of: line, into: &builder)
            return
        }
        let range = inlines.inside(range)
        guard let pair = inlines.innermost(format, holding: range) else {
            return
        }
        // Text left before or after the selection keeps the style, in a run of its own: the rendered view's split.
        // Styles inside it that a split cuts through close before the split and open again after (`**a *b ⟨c⟩* d**`).
        let inner = inlines.pairs.filter { other in
            other.open != pair.open && pair.content.lowerBound <= other.open.lowerBound && other.close.upperBound <= pair.content.upperBound
        }
        let crossing = { (split: Int) in inner.filter { $0.open.upperBound <= split && split <= $0.close.lowerBound } }
        let textEnd = inlines.textEnd(of: pair.content.lowerBound..<range.lowerBound, before: range, in: line.units)
        if textEnd == pair.content.lowerBound {
            builder.delete((base + pair.open.lowerBound)..<(base + pair.open.upperBound))
        } else {
            let cut = crossing(textEnd).sorted { $0.open.lowerBound < $1.open.lowerBound }
            builder.insert(cut.reversed().map { line.text($0.close) }.joined() + line.text(pair.close), at: base + textEnd)
            if !cut.isEmpty {
                builder.insert(cut.map { line.text($0.open) }.joined(), at: base + skippingSpaces(from: textEnd, in: line.units))
            }
        }
        let textStart = inlines.textStart(of: range.upperBound..<pair.content.upperBound, after: range, in: line.units)
        if textStart == pair.content.upperBound {
            builder.delete((base + pair.close.lowerBound)..<(base + pair.close.upperBound))
        } else {
            let cut = crossing(textStart).sorted { $0.close.lowerBound > $1.close.lowerBound }
            if !cut.isEmpty {
                var end = textStart
                while end > range.upperBound, LineInlines.isWhitespace(line.units[end - 1]) {
                    end -= 1
                }
                builder.insert(cut.reversed().map { line.text($0.close) }.joined(), at: base + end)
            }
            builder.insert(line.text(pair.open) + cut.map { line.text($0.open) }.joined(), at: base + textStart)
        }
        if textEnd == pair.content.lowerBound || textStart == pair.content.upperBound {
            let ends = (opening: textEnd == pair.content.lowerBound, closing: textStart == pair.content.upperBound)
            keepApart(inner, of: pair, losing: ends, of: line, into: &builder)
        }
    }

    /// Writes with tags the runs of `inner` right inside `pair`'s delimiters as they come off whose `*`s would then touch
    /// another run's outside it (`**a**<em>**b**</em>` losing Italic).
    private static func keepApart(
        _ inner: [LineInlines.Pair], of pair: LineInlines.Pair, losing ends: (opening: Bool, closing: Bool), of line: SourceLine,
        into builder: inout SourceEditBuilder
    ) {
        let units = line.units
        let inlines = LineInlines(units, in: line.prefixes.inlineRange(in: units))
        let first = ends.opening && joinsStars(at: pair.open.lowerBound, opening: true, in: units, inlines: inlines)
            ? inner.first { $0.open.lowerBound == pair.content.lowerBound && units[$0.open.lowerBound] == 0x2A } : nil
        let last = ends.closing && joinsStars(at: pair.close.upperBound, opening: false, in: units, inlines: inlines)
            ? inner.first { $0.close.upperBound == pair.content.upperBound && units[$0.close.lowerBound] == 0x2A } : nil
        let runs = [first, last].compactMap(\.self)
        for (index, run) in runs.enumerated() where index == 0 || run.open != runs[0].open {
            guard let tags = starlessTags(of: run.format) else {
                continue
            }
            builder.replace((line.start + run.open.lowerBound)..<(line.start + run.open.upperBound), with: tags.open)
            builder.replace((line.start + run.close.lowerBound)..<(line.start + run.close.upperBound), with: tags.close)
        }
    }

    private static func putOn(
        _ format: InlineFormat, over range: Range<Int>, of line: SourceLine, inlines: LineInlines, into builder: inout SourceEditBuilder
    ) {
        let base = line.start
        guard let delimiters = InlineSerializer.delimiters(of: format) else {
            builder.replace((base + range.lowerBound)..<(base + range.upperBound), with: InlineSerializer.code(line.text(range), backticks: 1))
            return
        }
        let range = inlines.inside(range)
        let runs = inlines.pairs.filter { $0.format == format }
        // A run the selection starts in, or one ending where it starts, goes on through it rather than closing; likewise
        // at its end. Runs inside it join the one it makes, which a run it joins gives its own delimiters.
        let joinsBefore = runs.first { run in
            run.close.upperBound == range.lowerBound
                || run.content.lowerBound <= range.lowerBound && range.lowerBound <= run.close.lowerBound && run.close.upperBound <= range.upperBound
        }
        let joinsAfter = runs.first { run in
            run.open.lowerBound == range.upperBound
                || range.lowerBound <= run.open.lowerBound && run.content.lowerBound <= range.upperBound && range.upperBound <= run.content.upperBound
        }
        let units = line.units
        let tags = joinsBefore == nil && joinsStars(at: range.lowerBound, opening: true, in: units, inlines: inlines)
            || joinsAfter == nil && joinsStars(at: range.upperBound, opening: false, in: units, inlines: inlines) ? starlessTags(of: format) : nil
        if let joinsBefore {
            builder.delete((base + joinsBefore.close.lowerBound)..<(base + joinsBefore.close.upperBound))
            if let tags {
                builder.replace((base + joinsBefore.open.lowerBound)..<(base + joinsBefore.open.upperBound), with: tags.open)
            }
        } else {
            builder.insert(tags?.open ?? joinsAfter.map { line.text($0.open) } ?? delimiters.open, at: base + range.lowerBound)
        }
        if let joinsAfter {
            builder.delete((base + joinsAfter.open.lowerBound)..<(base + joinsAfter.open.upperBound))
            let close = tags?.close ?? joinsBefore.map { line.text($0.close) }
            if let close, close != line.text(joinsAfter.close) {
                builder.replace((base + joinsAfter.close.lowerBound)..<(base + joinsAfter.close.upperBound), with: close)
            }
        } else {
            builder.insert(tags?.close ?? joinsBefore.map { line.text($0.close) } ?? delimiters.close, at: base + range.upperBound)
        }
        for run in runs where run.open.lowerBound >= range.lowerBound && run.close.upperBound <= range.upperBound
            && run.open != joinsBefore?.open && run.open != joinsAfter?.open {
            builder.delete((base + run.open.lowerBound)..<(base + run.open.upperBound))
            builder.delete((base + run.close.lowerBound)..<(base + run.close.upperBound))
        }
    }

    /// Whether a `*` put at `offset` would touch another run's `*`s or `~`s, which cmark then reads it with, or as text
    /// before punctuation: one closing right before it when `opening`, else one opening right after it (`**a**‸, b`).
    private static func joinsStars(at offset: Int, opening: Bool, in units: [UInt16], inlines: LineInlines) -> Bool {
        let delimiters: Set<UInt16> = [0x2A, 0x7E]
        if opening {
            return offset > 0 && delimiters.contains(units[offset - 1]) && inlines.pairs.contains { $0.close.upperBound == offset }
        }
        return offset < units.count && delimiters.contains(units[offset]) && inlines.pairs.contains { $0.open.lowerBound == offset }
    }

    /// The tags the serializer writes Bold and Italic with where `*`s would join another run's; nil for the others.
    private static func starlessTags(of format: InlineFormat) -> (open: String, close: String)? {
        switch format {
        case .bold: ("<strong>", "</strong>")
        case .italic: ("<em>", "</em>")
        default: nil
        }
    }

    /// Takes a code span's backticks off, and the space CommonMark strips inside each.
    private static func unwrap(_ code: LineInlines.CodeSpan, of line: SourceLine, into builder: inout SourceEditBuilder) {
        let inner = unpadded(code.content, in: line.units)
        builder.delete((line.start + code.whole.lowerBound)..<(line.start + inner.lowerBound))
        builder.delete((line.start + inner.upperBound)..<(line.start + code.whole.upperBound))
    }

    /// A code span's text without the one space CommonMark strips from each end when both have one.
    private static func unpadded(_ content: Range<Int>, in units: [UInt16]) -> Range<Int> {
        guard content.count >= 2, units[content.lowerBound] == 0x20, units[content.upperBound - 1] == 0x20,
              units[content].contains(where: { $0 != 0x20 }) else {
            return content
        }
        return (content.lowerBound + 1)..<(content.upperBound - 1)
    }
}
