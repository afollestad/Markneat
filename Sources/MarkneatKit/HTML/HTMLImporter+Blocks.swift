import Foundation

// MARK: - Tables

extension HTMLBlockBuilder {
    /// Inside a table, rows and cells build it; block elements in a cell only separate its words, since a cell is one
    /// line; inline styles work as anywhere.
    mutating func openInTable(_ tag: HTMLTag, declarations: [String: String]) -> [Effect] {
        // A table inside a cell is that cell's text: its rows and cells only separate words.
        if table?.inCell == true, ["table", "caption", "thead", "tbody", "tfoot", "tr", "td", "th"].contains(tag.name) {
            inline.appendCollapsed(" ")
            return [.wordBreak]
        }
        switch tag.name {
        case "caption":
            guard let waiting = table else {
                return []
            }
            table = nil
            return [.caption(before: waiting)] + styleEffects(of: tag, declarations: declarations)
        case "thead":
            table?.beginRowGroup()
            return [.rowGroup]
        case "tbody", "tfoot":
            table?.beginRowGroup()
            return [.rowGroup] + styleEffects(of: tag, declarations: declarations)
        case "tr":
            table?.beginRow()
            return [.row]
        case "td", "th":
            carryOpenStyles()
            _ = inline.finish(asCell: true)
            // A column no colon aligns starts each cell where its text does, as `start` does.
            let alignment: TableShape.Alignment = switch (tag.value(of: "align") ?? declarations["text-align"]).flatMap(WrittenAlignment.init) {
            case .left: .left
            case .center: .center
            case .right: .right
            case .end: direction == .rightToLeft ? .left : .right
            case .start, .natural, nil: .none
            }
            table?.beginCell(alignment: alignment, columns: Self.span(tag, "colspan"), rows: Self.span(tag, "rowspan"))
            return [.cell]
        case "br", "hr", "table":
            inline.appendCollapsed(" ")
            return []
        case "img":
            return openElement(tag)
        default:
            if Self.isBlockLevel(tag.name) {
                inline.appendCollapsed(" ")
                return [.wordBreak] + styleEffects(of: tag, declarations: declarations)
            }
            return openElement(tag) + styleEffects(of: tag, declarations: declarations)
        }
    }

    private static func span(_ tag: HTMLTag, _ name: String) -> Int {
        tag.value(of: name).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 1
    }

    /// The most columns a pasted table keeps.
    static let maximumColumns = 256

    static func isBlockLevel(_ name: String) -> Bool {
        blockElements.contains(name) || ["ul", "ol", "li", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6"].contains(name)
    }

    /// A table's rows as a GFM table: its first row is the header, as it must be in Markdown, whether or not the HTML
    /// marked it one, and every row gets as many cells as the widest. A column no cell starts in is left out: a page's
    /// `colspan` is often more than its table has.
    mutating func emitTable(_ table: TableBuilder) {
        // Every row gets the widest row's cells, so a page's freak row can't multiply the table's size past this.
        let columns = table.columnsStarted.sorted().prefix(Self.maximumColumns)
        guard !columns.isEmpty else {
            return
        }
        let alignments = zip(columns, columns.dropFirst() + [.max]).map { column, next in
            table.alignments[column].flatMap { $0.end <= next ? $0.alignment : nil } ?? .none
        }
        let shape = TableShape(id: document.makeIdentifier(), alignments: alignments)
        for (index, row) in table.rows.enumerated() {
            let cells = columns.map { $0 < row.count ? row[$0] : .empty }
            emit(.tableRow(TableRowInfo(table: shape, role: index == 0 ? .header : .body)), .cells(cells))
            if index == 0 {
                emit(.tableRow(TableRowInfo(table: shape, role: .delimiter)), .none)
            }
        }
    }
}

/// A table's rows as they're read.
struct TableBuilder {
    private(set) var rows: [[InlineContent]] = []
    /// The alignments of the first row's cells, which a GFM table holds per column, by column, and where each cell ends:
    /// one over several columns, as a title is, says nothing of theirs.
    private(set) var alignments: [Int: (alignment: TableShape.Alignment, end: Int)] = [:]
    private(set) var columnsStarted: Set<Int> = []
    private(set) var inCell = false
    private var row: [InlineContent]?
    /// How many rows a cell covers, this one included, by column.
    private var covered: [Int: Int] = [:]
    /// How many columns the cell being read covers.
    private var columns = 1

    /// What cells cover ends with their `thead`, `tbody` or `tfoot`, as a browser has it, however many rows they say.
    mutating func beginRowGroup() {
        endRow()
        covered = [:]
    }

    mutating func beginRow() {
        endRow()
        row = []
    }

    /// `columns` and `rows`: how many the cell covers, each but its first left empty, as Markdown merges none.
    mutating func beginCell(alignment: TableShape.Alignment, columns: Int, rows span: Int) {
        var row = row ?? []
        while covered[row.count] != nil {
            row.append(.empty)
        }
        self.columns = min(max(columns, 1), max(HTMLBlockBuilder.maximumColumns - row.count, 1))
        for column in row.count..<(row.count + self.columns) where column < HTMLBlockBuilder.maximumColumns {
            covered[column] = max(covered[column] ?? 0, span)
        }
        if rows.isEmpty {
            alignments[row.count] = (alignment, row.count + self.columns)
        }
        columnsStarted.insert(row.count)
        self.row = row
        inCell = true
    }

    mutating func endCell(_ content: InlineContent) {
        guard inCell else {
            return
        }
        row?.append(content)
        row?.append(contentsOf: Array(repeating: .empty, count: columns - 1))
        inCell = false
    }

    mutating func endRow() {
        guard let row else {
            return
        }
        if !row.isEmpty {
            rows.append(row)
        }
        covered = covered.compactMapValues { $0 > 1 ? $0 - 1 : nil }
        self.row = nil
    }
}

// MARK: - Converted spaces

extension HTMLTokenizer.Token {
    /// Whether `tokens` are what a browser writes for a space as it copies, so that no app collapses it: a span that says so,
    /// or says nothing, around one no-break space. More are an author's, Word's or Cocoa's, and may be an
    /// underlined blank to fill in.
    static func isConvertedSpace(_ tokens: ArraySlice<Self>) -> Bool {
        guard tokens.count == 3, case .tag(let opening)? = tokens.first, case .text(let text) = tokens[tokens.startIndex + 1],
              case .tag(let closing)? = tokens.last, opening.name == "span", !opening.isClosing, closing.name == "span", closing.isClosing else {
            return false
        }
        let isMarked = opening.attributes.isEmpty || opening.value(of: "class") == "Apple-converted-space"
        return isMarked && text == "\u{A0}"
    }
}

// MARK: - Preformatted text

extension HTMLBlockBuilder {
    mutating func beginPre(language: String?) {
        flushBlock()
        preDepth += 1
        if preDepth == 1 {
            preText = ""
            preLanguage = language
            preHasCode = false
        }
    }

    mutating func endPre() {
        preDepth -= 1
        guard preDepth == 0 else {
            return
        }
        var text = preText
        if text.hasPrefix("\n") {
            text.removeFirst()
        }
        while text.hasSuffix("\n") {
            text.removeLast()
        }
        guard !text.isEmpty else {
            return
        }
        // A lone `<pre>` with no `<code>` in it is how a browser shows a plain text file: Markdown, likely.
        if preLanguage != nil || preHasCode {
            isStyled = true
        }
        // A backtick fence's info string holds no backtick (CommonMark reads such a line as inline code): tildes, then.
        let info = preLanguage ?? ""
        let character: Character = info.contains("`") ? "~" : "`"
        let fence = max(3, Self.longestRun(of: character, in: text) + 1)
        emit(.code(.fenced(character: character.asciiValue ?? UInt8(ascii: "`"), length: fence, info: info)), .text(text))
    }

    /// Inside `<pre>`, tags only break lines (a `<div>` per line, as code editors copy) or name the language.
    mutating func openInPre(_ tag: HTMLTag) {
        if tag.name == "code" {
            preHasCode = true
            preLanguage = preLanguage ?? Self.language(of: tag)
        } else if tag.name == "br" {
            preText += "\n"
        } else if Self.blockElements.contains(tag.name), !preText.isEmpty, !preText.hasSuffix("\n") {
            preText += "\n"
        }
    }

    static func language(of tag: HTMLTag) -> String? {
        // Split at any space HTML allows there: a line ending kept in a name would end the fence's line.
        for name in (tag.value(of: "class") ?? "").split(whereSeparator: \.isWhitespace) {
            for prefix in ["language-", "lang-"] where name.hasPrefix(prefix) && name.count > prefix.count {
                return String(name.dropFirst(prefix.count))
            }
        }
        return nil
    }

    static func longestRun(of character: Character, in text: String) -> Int {
        var longest = 0
        var current = 0
        for scalar in text where scalar == character || current > 0 {
            if scalar == character {
                current += 1
                longest = max(longest, current)
            } else {
                current = 0
            }
        }
        return longest
    }
}

// MARK: - Open styles

extension HTMLBlockBuilder {
    /// Ends the styles still open over the inline text about to be finished, and starts them again from the start of
    /// whatever comes next: `<b><p>one</p><p>two</p></b>` bolds both.
    mutating func carryOpenStyles() {
        // Only those with a style: hundreds of open elements rebuilt at each of thousands of blocks take seconds.
        for index in elements.indices where elements[index].effects.contains(where: { $0.style != nil }) {
            elements[index].effects = elements[index].effects.map { effect in
                guard case let .style(style, start) = effect else {
                    return effect
                }
                inline.addSpan(style, from: start)
                return .style(style, start: 0)
            }
        }
    }

    /// A link ends the one open around it: Markdown holds no link in a link, and each of hundreds left open would lie over
    /// every block after. A browser keeps one around a table whose cell holds the other, which isn't worth cutting apart.
    mutating func endOpenLinks() {
        for index in elements.indices {
            for case let .style(style, start) in elements[index].effects where style.isLink {
                inline.addSpan(style, from: start)
            }
            elements[index].effects.removeAll { $0.style?.isLink == true }
        }
    }
}
