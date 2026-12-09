import Foundation

/// Format ▸ Block Style, the lists, and Quote, line by line: each selected line its own heading or item, as source mode
/// shows them.
extension SourceCommands {
    public static func apply(_ style: BlockStyle, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        let lines = SourceLines(text: text, states: states)
        let selection = selection.location..<NSMaxRange(selection)
        var builder = SourceEditBuilder()
        switch style {
        case .paragraph:
            makeParagraphs(over: selection, in: lines, into: &builder)
        case .heading(let level):
            guard (1...6).contains(level) else {
                return nil
            }
            makeHeadings(level, over: selection, in: lines, into: &builder)
        case .codeBlock:
            return makeCodeBlock(over: selection, in: lines)
        case .bulletedList, .numberedList, .taskList:
            guard applyList(style, over: selection, in: lines, into: &builder) else {
                return nil
            }
        case .quote:
            guard !cutsTable(selection, in: lines, reading: .max), quote(over: selection, in: lines, into: &builder) else {
                return nil
            }
        }
        return builder.edit(in: text, selecting: selection)
    }

    /// Whether `apply` would act, from the selection's first line alone: over more lines, it's asked to try.
    public static func canApply(_ style: BlockStyle, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> Bool {
        let lines = SourceLines(text: text, states: states)
        let first = lines.line(at: selection.location)
        let isOneLine = lines.lastLine(of: selection.location..<NSMaxRange(selection)).start == first.start
        let prefixes = first.prefixes
        switch style {
        case .paragraph:
            return first.kind == .code || (first.kind == .prose && prefixes.heading != nil) || !isOneLine
        case .heading(let level):
            guard (1...6).contains(level) else {
                return false
            }
            guard isOneLine else {
                return true
            }
            return takesBlockStyle(first) && prefixes.innermost?.box == nil && prefixes.heading?.count(of: first.units) != level
        case .codeBlock:
            return first.kind == .code || takesBlockStyle(first) || !isOneLine
        case .bulletedList, .numberedList, .taskList:
            guard !isOneLine || takesBlockStyle(first) && !takesInTable(below: first, in: lines, reading: 1) else {
                return false
            }
            return style != .taskList || prefixes.quotes.isEmpty || has(style, first)
        case .quote:
            guard !cutsTable(selection.location..<NSMaxRange(selection), in: lines, reading: 1) else {
                return false
            }
            return first.kind != .frontMatter && (first.kind != .prose || prefixes.markers.allSatisfy { $0.box == nil } || isQuoted(first))
        }
    }

    // MARK: Paragraph and headings

    private static func makeParagraphs(over selection: Range<Int>, in lines: SourceLines, into builder: inout SourceEditBuilder) {
        var unfenced: Set<Int> = []
        lines.forEachLine(covering: selection) { line in
            switch line.kind {
            case .code:
                if let fence = fence(holding: line, in: lines), unfenced.insert(fence.opener.start).inserted {
                    unfence(fence, in: lines, into: &builder)
                }
            case .prose:
                let prefixes = line.prefixes
                if let heading = prefixes.heading {
                    builder.delete((line.start + heading.lowerBound)..<(line.start + heading.upperBound))
                    if let close = prefixes.headingClose {
                        builder.delete((line.start + close.lowerBound)..<(line.start + close.upperBound))
                    }
                }
            case .frontMatter:
                break
            }
        }
    }

    private static func makeHeadings(_ level: Int, over selection: Range<Int>, in lines: SourceLines, into builder: inout SourceEditBuilder) {
        let marker = String(repeating: "#", count: level) + " "
        let single = lines.lastLine(of: selection).start == lines.lineStart(at: selection.lowerBound)
        lines.forEachLine(covering: selection) { line in
            // A task's box reads only with text after it, never a heading.
            guard takesBlockStyle(line), single || !line.isBlank, line.prefixes.innermost?.box == nil else {
                return
            }
            let prefixes = line.prefixes
            if let heading = prefixes.heading {
                if heading.count(of: line.units) != level {
                    builder.replace((line.start + heading.lowerBound)..<(line.start + heading.upperBound), with: marker)
                }
            } else {
                builder.insert(marker, at: line.start + prefixes.contentStart)
            }
        }
    }

    /// Whether `selection` starts or ends inside a table, whose rows quoted apart from the rest would leave it, or ends
    /// in a paragraph right above an unquoted one, which a quote put on it would take in as lazy lines.
    private static func cutsTable(_ selection: Range<Int>, in lines: SourceLines, reading limit: Int) -> Bool {
        let isRow = { (line: SourceLine?) in line.map { $0.kind == .prose && isTableRow($0) } ?? false }
        let first = lines.line(at: selection.lowerBound)
        let last = lines.lastLine(of: selection)
        if isRow(first) && isRow(lines.previous(before: first)) || isRow(last) && isRow(lines.next(after: last)) {
            return true
        }
        guard last.kind == .prose, last.prefixes.quotes.isEmpty, let below = tableRow(under: last, in: lines, reading: limit) else {
            return false
        }
        // An item's table goes with it, as the lines under it do.
        return !last.prefixes.markers.contains { item($0, quoteDepth: 0, holds: below) == true }
    }

    /// Prose a heading or list style can go on: not a break, nor a table's row.
    static func takesBlockStyle(_ line: SourceLine) -> Bool {
        guard line.takesInlines else {
            return false
        }
        let start = line.prefixes.contentStart
        return start >= line.units.count || line.units[start] != 0x7C
    }

    // MARK: Code blocks

    /// A fence's opening line and its closing one, which an unclosed fence lacks.
    struct Fence {
        let opener: SourceLine
        let closer: SourceLine?
    }

    /// The fence `line` is a line of: its opener, found going up, and its closer, going down.
    static func fence(holding line: SourceLine, in lines: SourceLines) -> Fence? {
        guard line.kind == .code else {
            return nil
        }
        var opener = line
        while case .fencedCode = opener.state {
            guard let previous = lines.previous(before: opener) else {
                return nil
            }
            opener = previous
        }
        var current = opener
        while let next = lines.next(after: current) {
            guard case .fencedCode = next.state else {
                return Fence(opener: opener, closer: nil)
            }
            if case .normal = next.next {
                // A line that ends the fence by leaving its quote isn't one of its lines.
                let isCloser = MarkdownLineLexer.lex(next.text(0..<next.units.count), startingIn: next.state).tokens.contains { $0.kind == .fence }
                return Fence(opener: opener, closer: isCloser ? next : nil)
            }
            current = next
        }
        return Fence(opener: opener, closer: nil)
    }

    /// Takes a fence's lines out, its code staying as Markdown. An opener on an item's marker line leaves the marker,
    /// its first code line joining it.
    private static func unfence(_ fence: Fence, in lines: SourceLines, into builder: inout SourceEditBuilder) {
        let opener = fence.opener
        let prefixes = opener.prefixes
        if !prefixes.markers.isEmpty, let next = lines.next(after: opener), next.start != fence.closer?.start {
            let quoteEnd = next.prefixes.quoteEnd
            let indent = min(SourceLinePrefixes.spacesEnd(next.units, from: quoteEnd), quoteEnd + prefixes.contentStart - prefixes.quoteEnd)
            builder.delete((opener.start + prefixes.contentStart)..<(next.start + indent))
        } else if !prefixes.markers.isEmpty {
            builder.delete((opener.start + prefixes.contentStart)..<opener.contentEnd)
        } else {
            builder.delete(opener.range)
        }
        guard let closer = fence.closer else {
            return
        }
        if closer.ending.isEmpty, closer.start > fence.opener.range.upperBound, let previous = lines.previous(before: closer) {
            // The last line: the line ending before it goes with it.
            builder.delete(previous.contentEnd..<closer.range.upperBound)
        } else {
            builder.delete(closer.range)
        }
    }

    private static func makeCodeBlock(over selection: Range<Int>, in lines: SourceLines) -> SourceEdit? {
        let first = lines.line(at: selection.lowerBound)
        var builder = SourceEditBuilder()
        switch first.kind {
        case .frontMatter:
            return nil
        case .code:
            guard let fence = fence(holding: first, in: lines) else {
                return nil
            }
            unfence(fence, in: lines, into: &builder)
            return builder.edit(in: lines.text, selecting: selection)
        case .prose:
            break
        }
        let ending = lineEnding(near: first, in: lines)
        if selection.isEmpty, first.isBlank, first.prefixes.innermost?.box == nil {
            let lead = first.text(0..<first.units.count)
            let continuation = continuation(of: first, in: lines)
            let fence = "```"
            let opener = (lead.isEmpty || lead.hasSuffix(" ") ? lead : lead + " ") + fence
            builder.replace(first.start..<first.contentEnd, with: opener + ending + continuation + ending + continuation + fence)
            let caret = first.start + opener.utf16.count + ending.utf16.count + continuation.utf16.count
            return builder.edit(in: lines.text, selection: caret..<caret)
        }
        var last = lines.lastLine(of: selection)
        if last.kind == .code, let closer = fence(holding: last, in: lines)?.closer {
            last = closer
        }
        guard takesBlockStyle(first) || last.start != first.start else {
            return nil
        }
        fence(from: first, to: last, in: lines, into: &builder)
        // A caret at the last line's end stays in the code, not past the closing fence written there.
        return builder.edit(in: lines.text, selecting: selection, caretForward: selection != last.contentEnd..<last.contentEnd)
    }

    private static func fence(from first: SourceLine, to last: SourceLine, in lines: SourceLines, into builder: inout SourceEditBuilder) {
        let ending = lineEnding(near: first, in: lines)
        let prefixes = first.prefixes
        var covered: [SourceLine] = []
        lines.forEachLine(covering: first.start..<last.contentEnd) { covered.append($0) }
        // Lines of one item stay in it: the fence goes at its text's column. Over lines leaving it, or a task's line,
        // whose box a fence would leave as text, the markers go into the code.
        let itemContinuation = continuation(of: first, in: lines)
        let itemIndent = itemContinuation.utf16.count - prefixes.quoteEnd
        let inItem = (itemIndent > 0 || !prefixes.markers.isEmpty) && prefixes.innermost?.box == nil && covered.dropFirst().allSatisfy { line in
            line.isBlank || (line.prefixes.markers.isEmpty
                && SourceLinePrefixes.spacesEnd(line.units, from: line.prefixes.quoteEnd) - line.prefixes.quoteEnd >= itemIndent)
        }
        let lead = !inItem ? prefixes.quoteEnd : prefixes.markers.isEmpty ? prefixes.quoteEnd + itemIndent : prefixes.contentStart
        let continuation = inItem ? itemContinuation : prefixes.quotePrefix(in: first.units)
        let indent = continuation.utf16.count - prefixes.quoteEnd
        let body = covered.enumerated().map { index, line in
            guard index > 0 else {
                return line.text(lead..<line.units.count)
            }
            let prefixes = line.prefixes
            let quoteEnd = prefixes.quotes.count >= first.prefixes.quotes.count ? prefixes.quoteEnd : 0
            let end = min(SourceLinePrefixes.spacesEnd(line.units, from: quoteEnd), quoteEnd + max(indent, 0))
            return line.text(end..<line.units.count)
        }
        let fence = String(repeating: "`", count: LeafRenderer.fenceLength(UInt8(ascii: "`"), 3, body: body))
        if inItem {
            builder.insert(fence + ending + continuation, at: first.start + lead)
        } else {
            builder.insert(continuation + fence + ending, at: first.start)
        }
        builder.insert(ending + continuation + fence, at: last.contentEnd)
    }

    /// The prefix a new line under `line` starts with in its containers: for an item's later line, the item's text
    /// column, found going up, never a deeper indentation (indented code) or one outside any item.
    static func continuation(of line: SourceLine, in lines: SourceLines) -> String {
        let prefixes = line.prefixes
        guard prefixes.markers.isEmpty, line.kind != .frontMatter, let column = itemColumn(of: line, in: lines) else {
            return prefixes.continuation(in: line.units)
        }
        return prefixes.quotePrefix(in: line.units) + String(repeating: " ", count: column)
    }

    private static func itemColumn(of line: SourceLine, in lines: SourceLines) -> Int? {
        let prefixes = line.prefixes
        let indentation = prefixes.contentStart - prefixes.quoteEnd
        guard indentation > 0 else {
            return nil
        }
        var current = line
        for _ in 0..<listScanLimit {
            guard let previous = lines.previous(before: current), previous.kind != .frontMatter else {
                return nil
            }
            current = previous
            if previous.kind == .code || previous.isBlank {
                continue
            }
            let above = previous.prefixes
            let depth = prefixes.quotes.count
            // An item can start with a quote: its marker is before it.
            let holders = above.markers.filter { $0.quoteDepth == depth }
            // An indented quote is in an item and passed; one the line is inside of, or out of, ends the look.
            if above.quotes.count > depth, holders.isEmpty, above.quotes[depth].lowerBound > (depth > 0 ? above.quotes[depth - 1].upperBound : 0) {
                continue
            }
            guard above.quotes.count == depth || !holders.isEmpty else {
                return nil
            }
            if let marker = holders.last(where: { $0.contentColumn <= indentation }) {
                return marker.contentColumn
            }
            if above.markers.isEmpty, above.contentStart == above.quoteEnd {
                return nil
            }
        }
        return nil
    }

    /// Blank lines around text that was `first` to `last` of a list item and is now a paragraph: without, it would run on
    /// into the text above (a lazy continuation), or take in the ordered list after it, which can't interrupt it. An item
    /// after it that the same command makes a paragraph, before `commandEnd`, puts the blank line in itself.
    /// `item`: the line and the marker taken off it. `shifts`: how far, by quote depth, the same command moves its line.
    /// Returns where the blank line after goes.
    @discardableResult
    static func separate(
        _ item: ItemShift, through last: SourceLine, shiftedBy shifts: [Int: Int] = [:], commandEnd: Int, in lines: SourceLines,
        into builder: inout SourceEditBuilder
    ) -> Int? {
        let first = item.line
        let blank = blankLine(continuing: quotePrefix(of: item, shiftedBy: shifts))
        // A marker left before it still starts an item.
        if let previous = lines.previous(before: first), previous.kind == .prose, !previous.isBlank,
           previous.prefixes.heading == nil, !previous.prefixes.isThematicBreak,
           !first.prefixes.markers.contains(where: { $0.range.lowerBound < item.marker.range.lowerBound }) {
            builder.insert(blank + previous.ending, at: first.start)
        }
        guard last.start == first.start || last.prefixes.markers.isEmpty, let next = lines.next(after: last), next.start >= commandEnd,
              next.kind == .prose, let marker = next.prefixes.markers.first, let number = marker.number, number != 1,
              marker.column <= item.marker.column else {
            return nil
        }
        builder.insert(blank + last.ending, at: next.start)
        return next.start
    }

    /// A blank line before `next`, the line after the lines under `item`, a list item now a paragraph: an ordered list
    /// there can't interrupt the last of them, so would run on into it. The caller skips a line another blank line
    /// already goes before.
    static func separate(
        _ item: ItemShift, lastUnder next: SourceLine, shiftedBy shifts: [Int: Int], in lines: SourceLines, into builder: inout SourceEditBuilder
    ) {
        // After an item's line, the ordered list doesn't reach the paragraph, so it can start there.
        guard next.kind == .prose, let marker = next.prefixes.markers.first, let number = marker.number, number != 1,
              marker.column <= item.marker.column, let last = lines.previous(before: next), !last.isBlank, last.prefixes.markers.isEmpty else {
            return
        }
        builder.insert(blankLine(continuing: quotePrefix(of: item, shiftedBy: shifts)) + last.ending, at: next.start)
    }

    /// The last line of the text `line` starts: down past the lines that run on from it, not past a blank line, a marker,
    /// a heading, or a break.
    static func textEnd(from line: SourceLine, in lines: SourceLines) -> SourceLine {
        var last = line
        for _ in 0..<listScanLimit {
            guard let next = lines.next(after: last), next.kind == .prose, !next.isBlank, next.prefixes.markers.isEmpty,
                  next.prefixes.heading == nil, !next.prefixes.isThematicBreak, next.prefixes.quotes.count == line.prefixes.quotes.count else {
                break
            }
            last = next
        }
        return last
    }

    /// The line ending new lines take: the line's own, or the one before it at the text's end.
    static func lineEnding(near line: SourceLine, in lines: SourceLines) -> String {
        if !line.ending.isEmpty {
            return line.ending
        }
        return lines.previous(before: line).map(\.ending).flatMap { $0.isEmpty ? nil : $0 } ?? "\n"
    }
}

extension Range<Int> {
    /// A heading marker's level: its `#`s, without the spaces after them.
    fileprivate func count(of units: [UInt16]) -> Int {
        units[self].prefix { $0 == 0x23 }.count
    }
}
