import Foundation

/// Insert ▸'s blocks, links, and images as source mode writes them: a block on the caret's empty line, or after the
/// caret's paragraph, in its containers, with blank lines around it, the way `MarkdownDocument.insert(_:at:)` places one.
extension SourceCommands {
    public static func insert(_ command: InsertCommand, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        let lines = SourceLines(text: text, states: states)
        let selection = selection.location..<NSMaxRange(selection)
        switch command {
        case .divider, .codeBlock, .table, .taskList, .quote:
            return insertBlock(command, at: lines.lastLine(of: selection), in: lines)
        case .frontMatter:
            return insertFrontMatterLine(in: lines)
        case .tags:
            return insertTag(in: lines)
        case .link:
            return link(over: selection, in: lines)
        case .image, .sketch, .footnote:
            // The editor brings images in and numbers notes first (`images(_:in:selection:states:)`, `footnote`).
            return nil
        }
    }

    /// Whether `insert`, `images`, or `footnote` can act, from the selection's last line (for images, its first too
    /// and the lines either side) or the front matter.
    public static func canInsert(_ command: InsertCommand, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> Bool {
        let lines = SourceLines(text: text, states: states)
        let line = lines.lastLine(of: selection.location..<NSMaxRange(selection))
        // Front matter left open, or too long for the header, takes neither.
        let opensFrontMatter = lines.line(startingAt: 0, in: .normal).kind == .frontMatter
        switch command {
        case .frontMatter:
            return !opensFrontMatter || frontMatter(in: lines) != nil
        case .tags:
            return frontMatter(in: lines).map { FrontMatterFields(reading: $0.text) != nil } ?? !opensFrontMatter
        case .taskList:
            let prefixes = line.prefixes
            return line.kind != .frontMatter && prefixes.quotes.isEmpty && !(line.isBlank && prefixes.innermost?.box != nil)
        case .link:
            return line.takesInlines && selection.location >= line.start
                && linkSelection(selection.location..<NSMaxRange(selection), on: line) != nil
        case .image, .sketch:
            // Past `imageLines`' blank ends, which a menu can't walk: `images` beeps if they cut a table.
            let first = lines.line(at: selection.location)
            guard first.takesInlines && line.takesInlines && (first.start == line.start || takesTablesWhole(from: first, to: line, in: lines)) else {
                return false
            }
            // A sketch goes in sized, which a table's cell isn't, as the rendered view has it (`InlineContent.canResizeImage`).
            return command == .image || !(isInTable(first, in: lines) || isInTable(line, in: lines))
        case .footnote:
            return footnotePlace(on: line, after: NSMaxRange(selection)) != nil
        case .divider, .codeBlock, .table, .quote:
            return line.kind != .frontMatter
        }
    }

    // MARK: Blocks

    /// A new block's lines and where the caret goes in them.
    private struct Snippet {
        let lines: [String]
        let caretLine: Int
        /// Into the caret's line, past its containers' prefix; its end when nil.
        var caretOffset: Int?
    }

    private static func snippet(_ command: InsertCommand) -> Snippet {
        switch command {
        case .divider:
            return Snippet(lines: ["---", ""], caretLine: 1)
        case .codeBlock:
            return Snippet(lines: ["```", "", "```"], caretLine: 1)
        case .table:
            let columns = MarkdownDocument.newTableColumns
            let row = LeafRenderer.tableRow(Array(repeating: "", count: columns))
            let rows = [row, LeafRenderer.delimiterRow(Array(repeating: .none, count: columns))]
                + Array(repeating: row, count: MarkdownDocument.newTableRows)
            return Snippet(lines: rows, caretLine: 0, caretOffset: 2)
        case .taskList:
            return Snippet(lines: ["- [ ] "], caretLine: 0)
        default:
            return Snippet(lines: ["> "], caretLine: 0)
        }
    }

    /// The line a block goes on or after: after code, its fence's closing line, as the rendered view inserts after a
    /// code block.
    private static func insertionLine(for command: InsertCommand, at line: SourceLine, in lines: SourceLines) -> SourceLine? {
        switch line.kind {
        case .frontMatter:
            return nil
        case .code, .prose:
            guard let line = line.kind == .code ? fence(holding: line, in: lines)?.closer : line else {
                return nil
            }
            // cmark-gfm finds a task box only on a line that starts with its item's marker, never after a quote's `>`.
            return command == .taskList && !line.prefixes.quotes.isEmpty ? nil : line
        }
    }

    private static func insertBlock(_ command: InsertCommand, at caretLine: SourceLine, in lines: SourceLines) -> SourceEdit? {
        guard let line = insertionLine(for: command, at: caretLine, in: lines) else {
            return nil
        }
        let prefixes = line.prefixes
        if line.isBlank, command == .taskList, let marker = prefixes.innermost {
            return makeTask(line, marker: marker, in: lines)
        }
        let ending = lineEnding(near: line, in: lines)
        var builder = SourceEditBuilder()
        let continuation = continuation(of: line, in: lines)
        let blank = blankLine(continuing: continuation)
        // `- ---` would be a break, not an item holding one.
        // An empty task's line keeps its box, which is its text: the block goes under it.
        let replacesLine = line.isBlank && prefixes.innermost?.box == nil
        // A task in an item goes in its list tight, as the rendered view adds one; a blank line would loosen it.
        let tight = command == .taskList && !replacesLine && !continuation.isEmpty
        let dashed = replacesLine && prefixes.innermost.map { line.text($0.range).hasPrefix("-") } == true
        let snippet = command == .divider && dashed ? Snippet(lines: ["***", ""], caretLine: 1) : snippet(command)
        var written: [String] = []
        let replaced: Range<Int>
        var lead = ""
        if replacesLine {
            // The empty line becomes it, its containers' markers kept.
            replaced = line.start..<line.contentEnd
            let markers = line.text(0..<line.units.count)
            lead = markers.isEmpty || markers.hasSuffix(" ") ? markers : markers + " "
            // A plain blank line is a block's own, apart from text above; an empty item is one already.
            if prefixes.markers.isEmpty, let previous = lines.previous(before: line), !previous.isBlank || previous.kind != .prose {
                written.append(blank)
            }
        } else {
            let last = line.kind == .code ? line : paragraphEnd(from: line, in: lines)
            replaced = last.contentEnd..<last.contentEnd
            lead = continuation
            written += tight ? [""] : ["", blank]
        }
        let firstLine = written.count
        for (index, text) in snippet.lines.enumerated() {
            let prefix = index == 0 ? lead : continuation
            written.append(text.isEmpty ? (index == snippet.caretLine ? continuation : blank) : prefix + text)
        }
        let after = lines.next(after: lines.line(at: replaced.upperBound))
        if prefixes.markers.isEmpty || !replacesLine, !tight, let after, !after.isBlank || after.kind != .prose {
            written.append(blank)
        }
        let joined = written.joined(separator: ending)
        builder.replace(replaced, with: joined)
        let caretLine = firstLine + snippet.caretLine
        let before = written[..<caretLine].reduce(0) { $0 + $1.utf16.count + ending.utf16.count }
        let lineText = written[caretLine]
        let caretPrefix = snippet.caretLine == 0 ? lead : continuation
        let offset = snippet.caretOffset.map { caretPrefix.utf16.count + $0 } ?? lineText.utf16.count
        let caret = replaced.lowerBound + before + offset
        return builder.edit(in: lines.text, selection: caret..<caret)
    }

    /// An empty item made a task, as the rendered view makes its empty item one; nil for a task already.
    private static func makeTask(_ line: SourceLine, marker: SourceLinePrefixes.Marker, in lines: SourceLines) -> SourceEdit? {
        guard marker.box == nil else {
            return nil
        }
        var builder = SourceEditBuilder()
        let written = line.text(marker.range).trimmingCharacters(in: .whitespaces) + " [ ] "
        builder.replace((line.start + marker.range.lowerBound)..<line.contentEnd, with: written)
        let caret = line.start + marker.range.lowerBound + written.utf16.count
        return builder.edit(in: lines.text, selection: caret..<caret)
    }

    /// The last line of the paragraph `line` is in: going down past lines that continue it, not past a blank line or one
    /// that starts a block of its own.
    private static func paragraphEnd(from line: SourceLine, in lines: SourceLines) -> SourceLine {
        var last = line
        guard line.prefixes.heading == nil, !line.prefixes.isThematicBreak else {
            return line
        }
        for _ in 0..<listScanLimit {
            guard let next = lines.next(after: last), next.kind == .prose, !next.isBlank else {
                break
            }
            let prefixes = next.prefixes
            // An item's marker, a heading, or a break starts a block of its own.
            if !prefixes.markers.isEmpty || prefixes.heading != nil || prefixes.isThematicBreak
                || prefixes.quotes.count != line.prefixes.quotes.count {
                break
            }
            last = next
        }
        return last
    }

    // MARK: Links and images

    /// Insert ▸ Link… (⌘K): the selection as a link's text with the caret where its address goes; a link the caret is in
    /// has its address selected; at a caret elsewhere, an empty link to type into.
    private static func link(over selection: Range<Int>, in lines: SourceLines) -> SourceEdit? {
        let line = lines.line(at: selection.lowerBound)
        guard line.takesInlines, let selection = linkSelection(selection, on: line) else {
            return nil
        }
        let start = selection.lowerBound - line.start
        let end = selection.upperBound - line.start
        let tokens = MarkdownLineLexer.lex(line.text(0..<line.units.count), startingIn: .normal).tokens
        for (index, token) in tokens.enumerated() where token.kind == .link && index + 1 < tokens.count {
            let url = tokens[index + 1]
            guard url.kind == .url, url.range.lowerBound == token.range.upperBound,
                  token.range.lowerBound <= start, end <= url.range.upperBound else {
                continue
            }
            // The address alone, not a title after it.
            let inner = (url.range.lowerBound + 1)..<(url.range.upperBound - 1)
            let end = line.units[inner].firstIndex { LineInlines.isWhitespace($0) } ?? inner.upperBound
            return SourceEdit(changes: [], selection: (line.start + inner.lowerBound)..<(line.start + end))
        }
        var builder = SourceEditBuilder()
        let selected = line.text(start..<end)
        if selection.isEmpty {
            builder.insert("[]()", at: selection.lowerBound)
            return builder.edit(in: lines.text, selection: (selection.lowerBound + 1)..<(selection.lowerBound + 1))
        }
        if isAddress(selected) {
            builder.replace(selection, with: "[](" + selected + ")")
            return builder.edit(in: lines.text, selection: (selection.lowerBound + 1)..<(selection.lowerBound + 1))
        }
        builder.replace(selection, with: "[" + selected + "]()")
        let caret = selection.lowerBound + selected.utf16.count + 3
        return builder.edit(in: lines.text, selection: caret..<caret)
    }

    /// A blank line in the containers `continuation` starts a line in: its quotes kept where they're indented, as in an item.
    static func blankLine(continuing continuation: String) -> String {
        String(continuation.reversed().drop { $0 == " " }.reversed())
    }

    /// `selection`, starting on `line`, kept to the line's text (`inlineRange`) short of its ending. Nil when it runs on
    /// past the line, or ends before that text starts.
    static func inlineSelection(_ selection: Range<Int>, on line: SourceLine) -> Range<Int>? {
        let inline = line.prefixes.inlineRange(in: line.units)
        let textEnd = line.start + inline.upperBound
        let start = max(selection.lowerBound, line.start + inline.lowerBound)
        if selection.isEmpty {
            return min(start, textEnd)..<min(start, textEnd)
        }
        let end = selection.upperBound == line.range.upperBound ? min(selection.upperBound, line.contentEnd) : selection.upperBound
        guard start <= end, end <= line.contentEnd else {
            return nil
        }
        return min(start, textEnd)..<min(max(start, end), textEnd)
    }

    /// `inlineSelection`, but nil over a table's `|`: brackets around one would split their text between cells.
    private static func linkSelection(_ selection: Range<Int>, on line: SourceLine) -> Range<Int>? {
        guard let selection = inlineSelection(selection, on: line) else {
            return nil
        }
        let pipes = isTableRow(line) ? LineInlines(line.units, in: line.prefixes.inlineRange(in: line.units)).pipes : []
        return pipes.contains { (selection.lowerBound - line.start..<selection.upperBound - line.start).contains($0) } ? nil : selection
    }

    /// Whether `text` reads as a web address, which goes in a link's parentheses rather than its brackets.
    private static func isAddress(_ text: String) -> Bool {
        !text.contains(where: \.isWhitespace) && (text.hasPrefix("https://") || text.hasPrefix("http://") || text.hasPrefix("mailto:"))
    }

    /// Images' Markdown (`MarkdownSerializer.markdown(of:)`), over the selection, each a paragraph of its own, or in a
    /// table's cell side by side, since a line break would end its row.
    public static func images(_ markdown: [String], in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        let lines = SourceLines(text: text, states: states)
        let selected = selection.location..<NSMaxRange(selection)
        // Over lines, they replace them all, from past the first's markers to short of the last's ending, a row whole.
        let (line, last) = imageLines(over: selected, in: lines)
        let several = last.start != line.start
        guard !markdown.isEmpty, line.takesInlines, last.takesInlines, !several || takesTablesWhole(from: line, to: last, in: lines) else {
            return nil
        }
        let inline = line.prefixes.inlineRange(in: line.units)
        let start = several && isTableRow(line)
            ? line.start + line.prefixes.contentStart
            : min(max(selected.lowerBound, line.start + inline.lowerBound), line.start + inline.upperBound)
        let lastEnd = last.start + last.prefixes.inlineRange(in: last.units).upperBound
        let end = several && isTableRow(last) ? last.contentEnd : selected.isEmpty ? start : min(selected.upperBound, lastEnd)
        let range = start..<max(start, end)
        let ending = lineEnding(near: line, in: lines)
        let continuation = continuation(of: line, in: lines)
        let blank = blankLine(continuing: continuation)
        // On a blank line, they keep apart from text either side, as `insertBlock`'s blocks do.
        let alone = line.isBlank && !several && line.prefixes.markers.isEmpty
        var markdown = markdown
        // The last, a sized image's tag, on a paragraph's line of its own with more of the block after it, would start an
        // HTML block that takes the rest in: broken, its first line holds no whole tag, as `MarkdownDocument.resizeImage`
        // writes it.
        let restOfLine = last.units[min(max(end - last.start, 0), last.units.count)...]
        if !alone, !isTableRow(line), line.prefixes.heading == nil, markdown.count > 1 || start == line.start + inline.lowerBound,
           restOfLine.allSatisfy(MarkdownLineLexer.isSpace), lines.next(after: last).map(\.isBlank) == false,
           let tag = markdown.last.flatMap(HTMLTag.init), tag.name == "img", let broken = tag.breakingBeforeLastAttribute {
            markdown[markdown.count - 1] = broken.replacingOccurrences(of: "\n", with: ending + continuation)
        }
        let joined = markdown.joined(separator: isTableRow(line) && !several ? " " : ending + blank + ending + continuation)
        let before = alone && lines.previous(before: line).map { !$0.isBlank || $0.kind != .prose } == true ? blank + ending + continuation : ""
        let after = alone && lines.next(after: line).map { !$0.isBlank || $0.kind != .prose } == true ? ending + blank : ""
        let replaced = before.isEmpty ? range : line.start..<range.upperBound
        var builder = SourceEditBuilder()
        builder.replace(replaced, with: before + joined + after)
        let caret = replaced.lowerBound + (before + joined).utf16.count
        return builder.edit(in: text, selection: caret..<caret)
    }

    /// The first and last lines `selected` covers, past blank ones at either end: images put over those would join the
    /// paragraphs beyond them. Over only blank lines, the first.
    private static func imageLines(over selected: Range<Int>, in lines: SourceLines) -> (first: SourceLine, last: SourceLine) {
        let top = lines.line(at: selected.lowerBound)
        var first = top
        var last = lines.lastLine(of: selected)
        while first.isBlank, first.start < last.start, let next = lines.next(after: first) {
            first = next
        }
        if first.isBlank {
            return (top, top)
        }
        while last.isBlank, last.start > first.start, let previous = lines.previous(before: last) {
            last = previous
        }
        return (first, last)
    }

    /// Whether `line` is a row of a table: a row beside another. Reads the lines either side.
    private static func isInTable(_ line: SourceLine, in lines: SourceLines) -> Bool {
        let isRow = { (line: SourceLine?) in line.map { $0.kind == .prose && isTableRow($0) } ?? false }
        return isRow(line) && (isRow(lines.previous(before: line)) || isRow(lines.next(after: line)))
    }

    /// Whether lines from `first` to `last` take in whole any table either is a row of: images put over part of one
    /// would be read as its rows. Reads the line before `first` and the one after `last`.
    private static func takesTablesWhole(from first: SourceLine, to last: SourceLine, in lines: SourceLines) -> Bool {
        let isRow = { (line: SourceLine?) in line.map { $0.kind == .prose && isTableRow($0) } ?? false }
        return !(isRow(first) && isRow(lines.previous(before: first))) && !(isRow(last) && isRow(lines.next(after: last)))
    }
}
