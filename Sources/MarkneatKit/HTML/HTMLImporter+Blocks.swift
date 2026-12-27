import Foundation

// MARK: - Tables

extension HTMLBlockBuilder {
    /// Inside a table, rows and cells build it; block elements in a cell only separate its words, since a cell is one
    /// line; inline styles work as anywhere.
    mutating func openInTable(_ tag: HTMLTag, declarations: [String: String]) -> [Effect] {
        // A table inside a cell is that cell's text: its rows and cells only separate words.
        if table?.inCell == true, ["table", "thead", "tbody", "tfoot", "tr", "td", "th"].contains(tag.name) {
            inline.appendCollapsed(" ")
            return [.wordBreak]
        }
        switch tag.name {
        case "thead":
            table?.inHead = true
            return [.head]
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
            table?.beginCell(header: tag.name == "th", alignment: alignment)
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

    /// The most columns a pasted table keeps.
    static let maximumColumns = 256

    static func isBlockLevel(_ name: String) -> Bool {
        blockElements.contains(name) || ["ul", "ol", "li", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6"].contains(name)
    }

    /// A table's rows as a GFM table: its first row is the header, as it must be in Markdown, whether or not the HTML
    /// marked it one, and every row gets as many cells as the widest.
    mutating func emitTable(_ table: TableBuilder) {
        // Every row gets the widest row's cells, so a page's freak row can't multiply the table's size past this.
        guard let widest = table.rows.map(\.count).max(), widest > 0 else {
            return
        }
        let columns = min(widest, Self.maximumColumns)
        var alignments = table.alignments
        alignments += Array(repeating: .none, count: max(columns - alignments.count, 0))
        let shape = TableShape(id: document.makeIdentifier(), alignments: Array(alignments.prefix(columns)))
        for (index, row) in table.rows.enumerated() {
            var cells = Array(row.prefix(columns))
            cells += Array(repeating: InlineContent.empty, count: columns - cells.count)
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
    /// The first row's cell alignments, which a GFM table holds per column.
    private(set) var alignments: [TableShape.Alignment] = []
    var inHead = false
    private(set) var inCell = false
    private var row: [InlineContent]?

    mutating func beginRow() {
        endRow()
        row = []
    }

    mutating func beginCell(header: Bool, alignment: TableShape.Alignment) {
        if row == nil {
            row = []
        }
        if rows.isEmpty {
            alignments.append(alignment)
        }
        inCell = true
    }

    mutating func endCell(_ content: InlineContent) {
        guard inCell else {
            return
        }
        row?.append(content)
        inCell = false
    }

    mutating func endRow() {
        if let row, !row.isEmpty {
            rows.append(row)
        }
        row = nil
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
