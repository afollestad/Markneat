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
            guard quote(over: selection, in: lines, into: &builder) else {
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
            return takesBlockStyle(first) && prefixes.heading?.count(of: first.units) != level
        case .codeBlock:
            return first.kind == .code || takesBlockStyle(first) || !isOneLine
        case .bulletedList, .numberedList, .taskList:
            guard takesBlockStyle(first) || !isOneLine else {
                return false
            }
            return style != .taskList || prefixes.quotes.isEmpty || has(style, first)
        case .quote:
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
            guard takesBlockStyle(line), single || !line.isBlank else {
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
            // A quote inside the item is passed; one the line is inside of, or out of, ends the look.
            if above.quotes.count > prefixes.quotes.count, above.quotes[prefixes.quotes.count].lowerBound - prefixes.quoteEnd >= indentation {
                continue
            }
            guard above.quotes.count == prefixes.quotes.count else {
                return nil
            }
            if let marker = above.markers.last(where: { $0.contentColumn <= indentation }) {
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
    static func separate(
        _ first: SourceLine, through last: SourceLine, commandEnd: Int, in lines: SourceLines, into builder: inout SourceEditBuilder
    ) {
        let blank = blankLine(continuing: first.prefixes.quotePrefix(in: first.units))
        if let previous = lines.previous(before: first), previous.kind == .prose, !previous.isBlank,
           previous.prefixes.heading == nil, !previous.prefixes.isThematicBreak {
            builder.insert(blank + previous.ending, at: first.start)
        }
        guard last.start == first.start || last.prefixes.markers.isEmpty, let next = lines.next(after: last), next.start >= commandEnd,
              next.kind == .prose, let marker = next.prefixes.markers.first, let number = marker.number, number != 1,
              marker.column <= first.prefixes.markers.first?.column ?? 0 else {
            return
        }
        builder.insert(blank + last.ending, at: next.start)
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

    // MARK: Quotes

    private static func isQuoted(_ line: SourceLine) -> Bool {
        if case .fencedCode(let open) = line.state {
            return open.quoteDepth > 0
        }
        return !line.prefixes.quotes.isEmpty
    }

    private static func quote(over selection: Range<Int>, in lines: SourceLines, into builder: inout SourceEditBuilder) -> Bool {
        // A fence the selection starts or ends in is quoted whole, or its lines would leave it.
        var start = lines.line(at: selection.lowerBound)
        var last = lines.lastLine(of: selection)
        if start.kind == .code, let fence = fence(holding: start, in: lines) {
            start = fence.opener
        }
        if last.kind == .code, let closer = fence(holding: last, in: lines)?.closer {
            last = closer
        }
        var quoted: [SourceLine] = []
        lines.forEachLine(covering: start.start..<last.contentEnd) { line in
            if line.kind != .frontMatter {
                quoted.append(line)
            }
        }
        let filled = quoted.filter { !$0.isBlank || isQuoted($0) }
        guard !filled.isEmpty else {
            if selection.isEmpty, let line = quoted.first {
                builder.insert("> ", at: line.start)
                return true
            }
            return false
        }
        if filled.allSatisfy(isQuoted) {
            for line in quoted {
                if let marker = quoteMarker(of: line) {
                    builder.delete((line.start + marker.lowerBound)..<(line.start + marker.upperBound))
                }
            }
            return true
        }
        // A quote's `>` before a task item would make its box text.
        guard !quoted.contains(where: { $0.kind == .prose && $0.prefixes.markers.contains { $0.box != nil } }) else {
            return false
        }
        for line in quoted {
            builder.insert(line.units.isEmpty ? ">" : "> ", at: line.start)
        }
        return true
    }

    /// A line's outermost `>` and the space after it: in a fence, where the fence's quotes put it.
    private static func quoteMarker(of line: SourceLine) -> Range<Int>? {
        if case .fencedCode(let open) = line.state, open.quoteDepth == 0 {
            return nil
        }
        return line.prefixes.quotes.first
    }
}

extension Range<Int> {
    /// A heading marker's level: its `#`s, without the spaces after them.
    fileprivate func count(of units: [UInt16]) -> Int {
        units[self].prefix { $0 == 0x23 }.count
    }
}
