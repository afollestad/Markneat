import Foundation

/// HTML another app put on the pasteboard, as blocks to paste: paragraphs, headings, lists, quotes, code, dividers, and
/// tables, with bold, italic, underline, strikethrough, code, links, images, and line breaks inside them, and the
/// footnotes that came with their notes (`HTMLFootnotes`).
///
/// Anything else reads as its text. Styles come from tags and from the inline `style` attributes browsers and word
/// processors write (Google Docs bolds with `font-weight:700`, and wraps everything in a `<b>` that isn't bold).
public enum HTMLImporter {
    /// `html` as a fragment to paste, or `nil` when it holds nothing but plain text (unstyled paragraphs, or a lone `<pre>`
    /// as a browser shows a plain text file): the pasteboard's plain text, read as Markdown, says more then.
    public static func fragment(from html: String) -> DocumentFragment? {
        let tokens = HTMLTokenizer.tokens(html)
        let footnotes = HTMLFootnotes(tokens)
        // The markers are read as they will be once their notes follow, or a note's text would write one as text.
        let labels = Set(footnotes.notes.map { ReferenceTable.footnoteKey(for: $0.label) })
        var builder = HTMLBlockBuilder()
        builder.document.references.addFootnoteKeys(labels)
        builder.read(tokens, in: 0..<tokens.count, footnotes: footnotes)
        builder.closeAll()
        let notes = footnotes.notes.map { note in
            var blocks = HTMLBlockBuilder()
            blocks.document.references.takeFootnotes(from: builder.document.references)
            blocks.read(tokens, in: note.tokens, footnotes: footnotes)
            blocks.closeAll()
            return (kind: LeafKind.raw(.footnoteDefinition), content: LeafContent.text(HTMLFootnotes.definition(note.label, blocks.document)))
        }
        guard builder.isStyled || !notes.isEmpty else {
            return nil
        }
        // In one insert: each insert reads every definition again, which takes seconds for a page of hundreds of notes.
        builder.document.insert(notes, at: builder.document.leaves.count, containers: .root)
        return DocumentFragment(document: builder.document)
    }
}

/// Builds a document from HTML tokens: an element stack says which containers, block, and styles are open, and each
/// element undoes what it opened when it closes, or when a tag that implies its end (another `<li>`, `<p>`) arrives.
struct HTMLBlockBuilder {
    /// What an open element did, undone as it closes.
    enum Effect {
        case block
        case quote
        case list
        case item(leaves: Int)
        /// The item before a list written straight in another list, open again to hold it.
        case itemAgain
        case heading
        case pre
        /// A style from `start` in the inline text being built; a block ending inside it carries it on to the next.
        case style(InlineStyle, start: Int)
        case table
        case rowGroup
        case row
        case cell
        /// A block inside a table cell, which a cell holds as words: a space separates what follows.
        case wordBreak
        /// An `align` attribute or `text-align` style, the alignment before it put back as it closes (`HTMLDisplay`).
        case alignment(previous: WrittenAlignment)
        /// A `dir` attribute or `direction` style, likewise.
        case direction(previous: WrittenDirection?)
        /// A `white-space` style, likewise.
        case lines(previous: Bool)
        /// A table's caption, read as the blocks before the table, which waits here for its end.
        case caption(before: TableBuilder)

        var style: InlineStyle? {
            if case .style(let style, _) = self {
                return style
            }
            return nil
        }
    }

    /// How deep open elements go before the rest are read as text: far past any real page's nesting.
    static let maximumDepth = 256

    struct Element {
        let name: String
        var effects: [Effect]
    }

    struct ListState {
        let id: UInt64
        let ordered: Bool
        let start: Int
        var next: Int
        /// The last item to close, and how many leaves there were then.
        var closed: (item: ContainerFrame, leaves: Int)?
    }

    static let blockElements: Set<String> = [
        "p", "div", "section", "article", "header", "footer", "main", "nav", "aside", "figure", "figcaption", "address",
        "dl", "dt", "dd", "center", "body", "html", "form", "fieldset", "details", "summary", "caption"
    ]
    private static let voidElements: Set<String> = [
        "br", "img", "hr", "input", "meta", "link", "wbr", "col", "source", "area", "base", "embed", "param", "track"
    ]

    var document = MarkdownParser.parse(SourceBuffer(""))
    /// Whether anything beyond plain paragraphs was made.
    var isStyled = false
    /// How many images have been taken in, none of which a later tag takes out: `HTMLDisplay` tells by this which tag
    /// made each one it shows.
    private(set) var imagesTaken = 0
    var elements: [Element] = []
    private var containers: [ContainerFrame] = []
    private var lists: [ListState] = []
    private var heading: Int?
    var inline = InlineBuffer()
    var preDepth = 0
    var preText = ""
    var preLanguage: String?
    var preHasCode = false
    var table: TableBuilder?
    /// Leaves made so far, to tell an item that got none (an empty item) from one that did.
    private var leafCount = 0
    /// The alignment and direction the elements open around the text say (`nil`, nothing), and each leaf's alignment
    /// and direction, as it was made (`HTMLDisplay`).
    var alignment = WrittenAlignment.natural
    var direction: WrittenDirection?
    private(set) var alignments: [HTMLDisplay.Alignment] = []
    private(set) var directions: [HTMLDisplay.Direction] = []
    /// Whether a line ending in the text breaks the line, as the `white-space` styles open around it say.
    private var keepsLines = false

    // MARK: Tags

    mutating func open(_ tag: HTMLTag) {
        let name = tag.name
        // Past this depth, tags are only text's wrapping: a page could nest thousands, and every open style is written
        // into every block after it.
        guard elements.count < Self.maximumDepth else {
            return
        }
        closeImplied(by: name)
        let declarations = tag.value(of: "style").map(Self.declarations) ?? [:]
        let whiteSpace = declarations["white-space"].map(WrittenAlignment.declared)
        var effects: [Effect] = []
        if preDepth > 0 {
            openInPre(tag)
        } else if table != nil {
            effects = openInTable(tag, declarations: declarations)
        } else if whiteSpace == "pre", Self.blockElements.contains(name) {
            beginPre(language: nil)
            effects = [.pre]
        } else {
            // Opened first, which ends the block before with the alignment it had; undone last, once the element's own
            // effects have ended its blocks with the alignment it gives them.
            let opened = openElement(tag) + styleEffects(of: tag, declarations: declarations)
            effects = alignmentEffects(of: tag, declarations: declarations) + opened
        }
        // A style already open adds nothing but another span over the same text. Never hashed: a link's address can be long,
        // and thousands of tags can open in it.
        effects.removeAll { effect in
            effect.style.map { style in elements.contains { $0.effects.contains { $0.style == style } } } == true
        }
        if effects.contains(where: { $0.style?.isLink == true }) {
            endOpenLinks()
        }
        guard !Self.voidElements.contains(name) else {
            return
        }
        if let whiteSpace, whiteSpace != "inherit" {
            effects.append(.lines(previous: keepsLines))
            keepsLines = ["pre", "pre-wrap", "pre-line", "break-spaces"].contains(whiteSpace)
        }
        elements.append(Element(name: name, effects: effects))
        // A self-closing element that isn't void (`<td/>`, `<table/>`) is an empty one, as XHTML writes it: left open, it
        // would take in everything after it.
        if tag.isSelfClosing {
            close(to: elements.count - 1)
        }
    }

    mutating func close(_ name: String) {
        guard let index = elements.lastIndex(where: { $0.name == name }) else {
            if name == "br" {
                lineBreak()
            }
            return
        }
        close(to: index)
    }

    mutating func closeAll() {
        close(to: 0)
        flushBlock()
    }

    private mutating func close(to index: Int) {
        while elements.count > index, let element = elements.popLast() {
            for effect in element.effects.reversed() {
                undo(effect)
            }
        }
    }

    /// Tags whose arrival ends an element left open: a new item ends the last one in its list, a new paragraph the
    /// last paragraph, a new row or cell the last one.
    private mutating func closeImplied(by name: String) {
        let ends: Set<String>
        let within: Set<String>
        switch name {
        case "li":
            (ends, within) = (["li"], ["ul", "ol"])
        case "p", "ul", "ol", "pre", "blockquote", "table", "hr", "h1", "h2", "h3", "h4", "h5", "h6":
            (ends, within) = (["p"], ["div", "li", "blockquote", "td", "th", "body"])
        case "dt", "dd":
            (ends, within) = (["dt", "dd"], ["dl"])
        case "tr":
            (ends, within) = (["tr", "caption"], ["table", "thead", "tbody", "tfoot"])
        case "td", "th":
            (ends, within) = (["td", "th", "caption"], ["tr", "table"])
        case "thead", "tbody", "tfoot":
            (ends, within) = (["caption"], ["table"])
        default:
            return
        }
        for index in elements.indices.reversed() {
            if within.contains(elements[index].name) {
                return
            }
            if ends.contains(elements[index].name) {
                close(to: index)
                return
            }
        }
    }

    mutating func openElement(_ tag: HTMLTag) -> [Effect] {
        let name = tag.name
        switch name {
        case "br":
            if tag.value(of: "class")?.contains("Apple-interchange-newline") != true {
                lineBreak()
            }
        case "hr":
            flushBlock()
            emit(.thematicBreak, .none)
        case "img":
            image(tag)
        case "input":
            checkbox(tag)
        case "blockquote":
            flushBlock()
            containers.append(.quote(id: document.makeIdentifier()))
            isStyled = true
            return [.quote]
        case "ul", "ol":
            flushBlock()
            let effects: [Effect] = reopenItem() ? [.itemAgain, .list] : [.list]
            // CommonMark's list numbers have at most nine digits; anything else wouldn't read back as a list.
            let written = name == "ol" ? tag.value(of: "start").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 1 : 1
            let start = min(max(written, 0), 999_999_000)
            lists.append(ListState(id: document.makeIdentifier(), ordered: name == "ol", start: start, next: start))
            return effects
        case "li":
            return [openItem()]
        case "h1", "h2", "h3", "h4", "h5", "h6":
            flushBlock()
            heading = Int(String(name.dropFirst()))
            return [.heading]
        case "pre":
            flushBlock()
            beginPre(language: Self.language(of: tag))
            return [.pre]
        case "table":
            flushBlock()
            table = TableBuilder()
            return [.table]
        default:
            if Self.blockElements.contains(name) {
                flushBlock()
                return [.block]
            }
            return Self.inlineStyle(of: tag).map { [.style($0, start: inline.length)] } ?? []
        }
        return []
    }

    private mutating func undo(_ effect: Effect) {
        switch effect {
        case .block:
            flushBlock()
        case .quote:
            flushBlock()
            containers.removeLast()
        case .list:
            flushBlock()
            lists.removeLast()
        case .item(let leaves):
            flushBlock()
            if leafCount == leaves {
                // An item with nothing in it is still an item.
                emit(.empty, .none)
            }
            closeItem()
        case .itemAgain:
            closeItem()
        case .heading:
            flushBlock()
            heading = nil
        case .pre:
            endPre()
        case .style(let style, let start):
            inline.addSpan(style, from: start)
        case .table:
            if var table {
                table.endRow()
                self.table = nil
                emitTable(table)
            }
        case .rowGroup:
            table?.beginRowGroup()
        case .row:
            table?.endRow()
        case .wordBreak:
            inline.appendCollapsed(" ")
        case .cell:
            carryOpenStyles()
            table?.endCell(inline.finish(asCell: true) ?? .empty)
        case .alignment(let previous):
            alignment = previous
        case .direction(let previous):
            direction = previous
        case .lines(let previous):
            keepsLines = previous
        case .caption(let table):
            flushBlock()
            self.table = table
        }
    }

    // MARK: Text

    mutating func text(_ text: String) {
        if preDepth > 0 {
            preText += text
            return
        }
        if let table {
            if table.inCell {
                inline.appendCollapsed(text)
            }
            return
        }
        inline.appendCollapsed(text, keepingLines: keepsLines)
    }

    private mutating func lineBreak() {
        if preDepth > 0 {
            preText += "\n"
        } else if table != nil {
            inline.appendCollapsed(" ")
        } else {
            inline.appendBreak()
        }
    }

    private mutating func image(_ tag: HTMLTag) {
        guard preDepth == 0, let source = tag.value(of: "src"), !source.isEmpty else {
            return
        }
        let spec = ImageSpec(
            source: source,
            alt: tag.value(of: "alt") ?? "",
            title: tag.value(of: "title"),
            width: tag.value(of: "width").flatMap { Int($0) },
            height: tag.value(of: "height").flatMap { Int($0) }
        )
        inline.appendImage(spec)
        imagesTaken += 1
        isStyled = true
    }

    /// A checkbox before an item's text makes it a task item.
    private mutating func checkbox(_ tag: HTMLTag) {
        guard tag.value(of: "type")?.lowercased() == "checkbox", inline.length == 0, case .listItem(var item) = containers.last,
              // Past the alignment an aligned item opens with.
              let opened = elements.last(where: { $0.name == "li" })?.effects.first(where: { if case .item = $0 { true } else { false } }),
              case .item(let leaves) = opened, leaves == leafCount else {
            return
        }
        item.task = tag.attributes.contains { $0.name.lowercased() == "checked" }
        containers[containers.count - 1] = .listItem(item)
    }

    // MARK: Blocks

    private mutating func openItem() -> Effect {
        flushBlock()
        if lists.isEmpty {
            lists.append(ListState(id: document.makeIdentifier(), ordered: false, start: 1, next: 1))
        }
        let list = lists[lists.count - 1]
        let marker: ListMarker = list.ordered
            ? .ordered(start: list.start, number: list.next, delimiter: UInt8(ascii: "."))
            : .bullet(UInt8(ascii: "-"))
        lists[lists.count - 1].next += 1
        let item = ListItemFrame(
            itemID: document.makeIdentifier(),
            listID: list.id,
            marker: marker,
            task: nil,
            contentIndent: ContainerPrefixes.width(of: marker) + 1,
            isTight: true
        )
        containers.append(.listItem(item))
        isStyled = true
        return .item(leaves: leafCount)
    }

    private mutating func closeItem() {
        let item = containers.removeLast()
        lists[lists.count - 1].closed = (item, leafCount)
    }

    /// Opens the last item again for a list written straight in its list, as Google Docs nests one. Not once something came
    /// between: an item's blocks are all in a row.
    private mutating func reopenItem() -> Bool {
        guard let parent = elements.last?.name, parent == "ul" || parent == "ol",
              let closed = lists.last?.closed, closed.leaves == leafCount else {
            return false
        }
        containers.append(closed.item)
        return true
    }

    /// Ends the paragraph or heading being built, as a leaf when it has any text.
    mutating func flushBlock() {
        guard table == nil else {
            return
        }
        carryOpenStyles()
        let keptBreaks = inline.keptBreaks
        guard let content = inline.finish(asCell: false) else {
            heading = nil
            return
        }
        if let heading {
            isStyled = true
            emit(.heading(level: heading, style: .atx(closed: false)), .inline(content))
        } else {
            // The plain text has the breaks its own lines make, and may be Markdown.
            if content.spans.contains(where: { $0.style != .hardBreak(.backslash) || !keptBreaks.contains($0.range.lowerBound) }) {
                isStyled = true
            }
            emit(.paragraph, .inline(content))
        }
    }

    mutating func emit(_ kind: LeafKind, _ content: LeafContent) {
        // Code says whether it's styled itself (`endPre`): a lone `<pre>` is plain text.
        let isCode = if case .code = kind { true } else { false }
        if kind != .paragraph, !isCode {
            isStyled = true
        }
        document.insert([(kind: kind, content: content)], at: document.leaves.count, containers: ContainerPath(containers))
        let layout = layoutOfNextBlock(content)
        alignments.append(layout.alignment)
        directions.append(layout.direction)
        leafCount += 1
    }
}
