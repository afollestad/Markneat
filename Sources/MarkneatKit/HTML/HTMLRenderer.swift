import Foundation

/// A document as HTML: what the clipboard offers other apps alongside the Markdown, and what export builds on.
///
/// Lists, quotes, and tables are built from the leaves' containers and rows; front matter and reference definitions,
/// which no Markdown renderer shows, are left out, and footnotes are gathered after the rest, numbered
/// (`FootnoteNotes`). Inline HTML the editor shows as source stays text here too, so a paste looks as the copy did.
public enum HTMLRenderer {
    /// How much of a note's own markup its HTML carries.
    public enum Markup: Sendable {
        /// All of it, for a browser the person opens the page in themselves or an app they paste into: HTML blocks as
        /// written, links wherever they lead.
        case asWritten
        /// None a web view would act on, for one showing a note nobody chose to trust. Quick Look's runs a page's
        /// scripts and loads whatever it names from the web, whatever content security policy the page states, so its
        /// page must hold nothing of the note's but text: HTML blocks as the editor shows them (`HTMLDisplay`, else
        /// their source), and links only where a click goes without asking (`LinkTarget`), the rest left as their text.
        /// Images still go where `imageSource` sends them, so give one that names nothing on the web.
        case inert
    }

    /// The blocks of `document` as an HTML fragment, each image's source passed through `imageSource` when there is one
    /// (export points them at copies beside the page), in images and in HTML blocks' `<img>` tags alike. Its footnotes
    /// follow, those something names, each marker and note linked to the other.
    public static func html(of document: MarkdownDocument, markup: Markup = .asWritten, imageSource: ((String) -> String)? = nil) -> String {
        let footnotes = FootnoteLinks(document.footnoteNotes(keepingUnreferenced: false), isLinked: true)
        return html(of: document, markup: markup, imageSource: imageSource, footnotes: footnotes)
    }

    /// `document` as a whole page, as the pasteboard's HTML: the charset keeps non-ASCII text readable in every app.
    /// Its footnotes follow, with those of `footnotes` it names but doesn't hold
    /// (`DocumentFragment.footnoteSources()`) and those nothing names, numbered but not linked: pasted, their addresses
    /// would be another page's.
    public static func page(of document: MarkdownDocument, footnotes sources: [String: String] = [:]) -> String {
        let footnotes = FootnoteLinks(document.footnoteNotes(keepingUnreferenced: true, sources: sources), isLinked: false)
        return "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"></head><body>\n"
            + html(of: document, markup: .asWritten, imageSource: nil, footnotes: footnotes) + "</body></html>\n"
    }

    /// One block's inline content as HTML; a footnote's marker as `footnotes` numbers it, or its source with none.
    static func inline(
        _ content: InlineContent,
        markup: Markup = .asWritten,
        imageSource: ((String) -> String)? = nil,
        footnotes: FootnoteLinks? = nil
    ) -> String {
        InlineHTMLWriter(content: content, markup: markup, imageSource: imageSource, footnotes: footnotes).html()
    }

    private static func html(of document: MarkdownDocument, markup: Markup, imageSource: ((String) -> String)?, footnotes: FootnoteLinks) -> String {
        var writer = HTMLBlockWriter(markup: markup, imageSource: imageSource, references: document.references, footnotes: footnotes)
        // A leaf of notes is written with the rest of them, below, or not at all; one that defines none is written where
        // it is, as before: the paragraph the file reads where an edit left it unfinished, else its source.
        for (index, leaf) in document.leaves.enumerated() where leaf.kind != .raw(.footnoteDefinition) || document.footnoteLabels(of: leaf).isEmpty {
            writer.write(leaf, content: document.content(at: index))
        }
        writer.finish()
        var output = writer.output
        guard !footnotes.notes.isEmpty else {
            return output
        }
        output += (endsInRule(document) ? "" : FootnoteLinks.separator) + FootnoteLinks.sectionOpening
        for note in footnotes.notes {
            var writer = HTMLBlockWriter(markup: markup, imageSource: imageSource, references: note.blocks.references, footnotes: footnotes)
            for (index, leaf) in note.blocks.leaves.enumerated() {
                writer.write(leaf, content: note.blocks.content(at: index))
            }
            writer.finish()
            let endsInParagraph = note.blocks.leaves.last.map { $0.kind == .paragraph && $0.containers.depth == 0 } ?? false
            output += footnotes.item(for: note, blocks: writer.output, endsInParagraph: endsInParagraph)
        }
        return output + FootnoteLinks.sectionClosing
    }

    /// Whether the text ends in a rule of the writer's own, which then parts the notes from it (`FootnoteLinks.separator`)
    /// as it does on paper (`gatheringFootnotes()`): the last block that shows something, past the definitions it was
    /// put above and the empty paragraph a divider made in the editor leaves under it.
    private static func endsInRule(_ document: MarkdownDocument) -> Bool {
        var index = document.leaves.count - 1
        while index >= 0 {
            let leaf = document.leaves[index]
            guard leaf.kind.isDefinition || document.writesNothing(at: index) else {
                return leaf.kind == .thematicBreak && leaf.containers.depth == 0
            }
            index -= 1
        }
        return false
    }

    /// An HTML block's source with each `<img>` tag's `src` passed through `imageSource`, the rest as written.
    static func rewritingImages(in html: String, _ imageSource: (String) -> String) -> String {
        var output = ""
        var written = html.startIndex
        for (range, tag) in HTMLTokenizer.imageTags(html) {
            guard let source = tag.value(of: "src") else {
                continue
            }
            let rewritten = imageSource(source)
            guard rewritten != source else {
                continue
            }
            var edited = tag
            edited.setAttribute("src", to: HTMLEntities.escapeAttribute(rewritten))
            output += html[written..<range.lowerBound] + edited.source
            written = range.upperBound
        }
        return output + html[written...]
    }
}

/// Opens and closes the elements leaves sit in as it writes them: a list for each run of one list's items, a quote for
/// each quote, a table for each run of one table's rows.
private struct HTMLBlockWriter {
    /// One open element a leaf's containers stand for.
    enum Open: Equatable {
        case quote(UInt64)
        case list(UInt64, ordered: Bool)
        case item(UInt64)
    }

    let markup: HTMLRenderer.Markup
    let imageSource: ((String) -> String)?
    /// The document's link definitions, for a definition an edit left unfinished, shown as the paragraph the file reads.
    let references: ReferenceTable
    /// How the next paragraph or heading is laid out, where something outside the document says: an HTML block's
    /// elements, for the blocks they stand for (`writeShown`).
    var layout: (alignment: HTMLDisplay.Alignment, direction: HTMLDisplay.Direction) = (.natural, .natural)
    /// The page's footnotes, for the numbers its markers show; `nil` in an HTML block's blocks, which hold no marker.
    let footnotes: FootnoteLinks?
    var output = ""
    private var open: [Open] = []
    private var table: UInt64?
    private var inBody = false
    /// A task item just opened, whose box goes before its first block's text.
    private var pendingTask: Bool?

    init(markup: HTMLRenderer.Markup, imageSource: ((String) -> String)?, references: ReferenceTable, footnotes: FootnoteLinks? = nil) {
        self.markup = markup
        self.imageSource = imageSource
        self.references = references
        self.footnotes = footnotes
    }

    mutating func write(_ leaf: Leaf, content: LeafContent) {
        let chain = Self.chain(for: leaf.containers)
        if leaf.kind.tableID != table || chain != open {
            closeTable()
        }
        let shared = zip(open, chain).prefix { $0 == $1 }.count
        close(to: shared)
        for (depth, element) in chain.enumerated().dropFirst(shared) {
            openElement(element, frame: leaf.containers.frames[Self.frameIndex(ofChainDepth: depth, in: leaf.containers)])
        }
        writeBlock(leaf, content: content)
    }

    mutating func finish() {
        closeTable()
        close(to: 0)
    }

    private static func chain(for containers: ContainerPath) -> [Open] {
        containers.frames.flatMap { frame -> [Open] in
            switch frame {
            case .quote(let id):
                [.quote(id)]
            case .listItem(let item):
                [.list(item.listID, ordered: item.marker.isOrdered), .item(item.itemID)]
            }
        }
    }

    /// The frame an element of the chain comes from: a list and its item share their frame.
    private static func frameIndex(ofChainDepth depth: Int, in containers: ContainerPath) -> Int {
        var chainDepth = 0
        for (index, frame) in containers.frames.enumerated() {
            if case .listItem = frame {
                chainDepth += 2
            } else {
                chainDepth += 1
            }
            if depth < chainDepth {
                return index
            }
        }
        return containers.frames.count - 1
    }

    private mutating func openElement(_ element: Open, frame: ContainerFrame) {
        switch (element, frame) {
        case (.quote, _):
            output += "<blockquote>\n"
        case (.list, .listItem(let item)):
            if case .ordered(_, let number, _) = item.marker {
                output += number == 1 ? "<ol>\n" : "<ol start=\"\(number)\">\n"
            } else {
                output += "<ul>\n"
            }
        case (.item, .listItem(let item)):
            output += "<li>"
            pendingTask = item.task
        default:
            break
        }
        open.append(element)
    }

    private mutating func close(to depth: Int) {
        while open.count > depth, let element = open.popLast() {
            switch element {
            case .quote:
                output += "</blockquote>\n"
            case .list(_, let ordered):
                output += ordered ? "</ol>\n" : "</ul>\n"
            case .item:
                writePendingTask()
                output += "</li>\n"
            }
        }
    }

    private mutating func writePendingTask() {
        guard let task = pendingTask else {
            return
        }
        pendingTask = nil
        output += task ? "<input type=\"checkbox\" checked disabled> " : "<input type=\"checkbox\" disabled> "
    }

    private mutating func closeTable() {
        guard table != nil else {
            return
        }
        output += inBody ? "</tbody>\n</table>\n" : "</table>\n"
        table = nil
        inBody = false
    }

    private mutating func writeBlock(_ leaf: Leaf, content: LeafContent) {
        if MarkdownDocument.paragraphText(ofUnreadDefinition: leaf.kind, content: content) != nil {
            // As the file reads it.
            var paragraph = leaf
            paragraph.kind = .paragraph
            writeBlock(paragraph, content: .inline(MarkdownDocument.paragraph(ofUnreadDefinition: content, references: references)))
            return
        }
        switch leaf.kind {
        case .paragraph:
            writePendingTask()
            let html = HTMLRenderer.inline(content.asInline, markup: markup, imageSource: imageSource, footnotes: footnotes)
            // A tight list's paragraphs aren't paragraphs of their own, as CommonMark renders them.
            if leaf.containers.listItem?.isTight == true, case .item = open.last {
                output += layoutAttributes.isEmpty ? html + "\n" : "<div\(layoutAttributes)>" + html + "</div>\n"
            } else {
                output += "<p\(layoutAttributes)>" + html + "</p>\n"
            }
        case .heading(let level, _):
            writePendingTask()
            let html = HTMLRenderer.inline(content.asInline, markup: markup, imageSource: imageSource, footnotes: footnotes)
            output += "<h\(level)\(layoutAttributes)>" + html + "</h\(level)>\n"
        case .code(let style):
            writePendingTask()
            let language = style.language.map { " class=\"language-\(HTMLEntities.escapeAttribute($0))\"" } ?? ""
            var text = content.asText
            if !text.isEmpty, !text.hasSuffix("\n") {
                text += "\n"
            }
            output += "<pre><code\(language)>" + HTMLEntities.escapeText(text) + "</code></pre>\n"
        case .thematicBreak:
            output += "<hr>\n"
        case .tableRow(let row):
            writeRow(row, content: content)
        case .htmlBlock:
            switch markup {
            case .asWritten:
                output += (imageSource.map { HTMLRenderer.rewritingImages(in: content.asText, $0) } ?? content.asText) + "\n"
            case .inert:
                writePendingTask()
                writeShown(htmlBlock: content.asText)
            }
        case .raw(let reason):
            if reason != .referenceDefinition {
                output += "<pre>" + HTMLEntities.escapeText(content.asText) + "</pre>\n"
            }
        case .frontMatter, .empty:
            break
        }
    }

    /// An HTML block as the editor shows it: the blocks its elements stand for, laid out as they say, or the source
    /// of one the editor shows as source. Either way none of its own markup is written.
    private mutating func writeShown(htmlBlock source: String) {
        guard let display = HTMLDisplay(html: source) else {
            output += "<pre>" + HTMLEntities.escapeText(source) + "</pre>\n"
            return
        }
        var writer = HTMLBlockWriter(markup: markup, imageSource: imageSource, references: display.document.references)
        for (index, leaf) in display.document.leaves.enumerated() {
            writer.layout = (display.alignments[index], display.directions[index])
            writer.write(leaf, content: display.document.content(at: index))
        }
        writer.finish()
        output += writer.output
    }

    /// `layout` as a block element's attributes; nothing where it says nothing.
    private var layoutAttributes: String {
        let direction = switch layout.direction {
        case .natural: ""
        case .leftToRight: " dir=\"ltr\""
        case .rightToLeft: " dir=\"rtl\""
        }
        let alignment = switch layout.alignment {
        case .natural: ""
        case .left: " style=\"text-align: left\""
        case .center: " style=\"text-align: center\""
        case .right: " style=\"text-align: right\""
        }
        return direction + alignment
    }

    private mutating func writeRow(_ row: TableRowInfo, content: LeafContent) {
        if table != row.table.id {
            table = row.table.id
            output += "<table>\n"
        }
        guard case .cells(let cells) = content else {
            return
        }
        let isHeader = row.role == .header
        if !isHeader, !inBody {
            inBody = true
            output += "<tbody>\n"
        }
        let element = isHeader ? "th" : "td"
        var html = isHeader ? "<thead>\n<tr>" : "<tr>"
        for (column, cell) in cells.enumerated() {
            let alignment = column < row.table.alignments.count ? row.table.alignments[column] : .none
            let align = switch alignment {
            case .none: ""
            case .left: " align=\"left\""
            case .center: " align=\"center\""
            case .right: " align=\"right\""
            }
            let text = HTMLRenderer.inline(cell, markup: markup, imageSource: imageSource, footnotes: footnotes)
            html += "<\(element)\(align)>" + text + "</\(element)>"
        }
        output += html + (isHeader ? "</tr>\n</thead>\n" : "</tr>\n")
    }
}

/// Writes inline content as properly nested HTML: styles that overlap are closed and reopened where they cross.
private struct InlineHTMLWriter {
    let content: InlineContent
    let markup: HTMLRenderer.Markup
    let imageSource: ((String) -> String)?
    let footnotes: FootnoteLinks?

    func html() -> String {
        let units = Array(content.text.utf16)
        let atoms = content.spans.filter(\.style.isAtom).sorted { $0.range.lowerBound < $1.range.lowerBound }
        // Outer spans first: the one starting earlier, then the longer one.
        let wrappers = content.spans.filter { !$0.style.isAtom && !$0.range.isEmpty && markup.writes($0.style) }
            .sorted { ($0.range.lowerBound, -$0.range.upperBound) < ($1.range.lowerBound, -$1.range.upperBound) }
        var walk = InlineSerializer.WrapperWalk(index: InlineSerializer.WrapperIndex(wrappers))
        var boundaries = Set([0, units.count])
        for span in content.spans {
            boundaries.insert(span.range.lowerBound)
            boundaries.insert(span.range.upperBound)
        }
        let points = boundaries.filter { $0 >= 0 && $0 <= units.count }.sorted()
        var output = ""
        var stack: [InlineSpan] = []
        var atomIndex = 0
        for (start, end) in zip(points, points.dropFirst()) {
            let active = walk.active(from: start, to: end)
            let shared = zip(stack, active).prefix { $0 == $1 }.count
            for span in stack[shared...].reversed() {
                output += span.style.closingTag
            }
            for span in active[shared...] {
                output += span.style.openingTag
            }
            stack = active
            while atomIndex < atoms.count, atoms[atomIndex].range.upperBound <= start {
                atomIndex += 1
            }
            if atomIndex < atoms.count, atoms[atomIndex].range.lowerBound <= start, atoms[atomIndex].range.upperBound >= end {
                let atom = atoms[atomIndex]
                if atom.range.lowerBound == start {
                    output += footnotes?.marker(for: atom.style)
                        ?? atom.style.atomHTML(text: String(decoding: units[atom.range], as: UTF16.self), imageSource: imageSource)
                }
                continue
            }
            output += HTMLEntities.escapeText(String(decoding: units[start..<end], as: UTF16.self))
        }
        for span in stack.reversed() {
            output += span.style.closingTag
        }
        return output
    }
}

private extension HTMLRenderer.Markup {
    /// Whether a run styled `style` gets its element. An inert page's links lead only to the web and mail, which open
    /// in their apps: any other address is a script (`javascript:`), another app's to act on, or a path the page's
    /// view can't follow, so its text stands alone.
    func writes(_ style: InlineStyle) -> Bool {
        guard self == .inert, case .link(let link) = style else {
            return true
        }
        if case .web = LinkTarget(destination: link.destination, document: nil) {
            return true
        }
        return false
    }
}

private extension InlineStyle {
    /// A run written as a whole, in place of its text.
    var isAtom: Bool {
        switch self {
        case .image, .footnoteReference, .softBreak, .hardBreak, .raw:
            true
        case .strong, .emphasis, .strikethrough, .code, .underline, .link:
            false
        }
    }

    var openingTag: String {
        switch self {
        case .strong: "<strong>"
        case .emphasis: "<em>"
        case .strikethrough: "<del>"
        case .code: "<code>"
        case .underline: "<u>"
        case .link(let link):
            "<a href=\"\(HTMLEntities.escapeAttribute(link.destination))\""
                + (link.title.map { " title=\"\(HTMLEntities.escapeAttribute($0))\"" } ?? "") + ">"
        default: ""
        }
    }

    var closingTag: String {
        switch self {
        case .strong: "</strong>"
        case .emphasis: "</em>"
        case .strikethrough: "</del>"
        case .code: "</code>"
        case .underline: "</u>"
        case .link: "</a>"
        default: ""
        }
    }

    /// An atom's HTML: raw source stays text, as the editor shows it, and so does the marker of a footnote the page
    /// doesn't show (`FootnoteLinks.marker(for:)` writes the others).
    func atomHTML(text: String, imageSource: ((String) -> String)?) -> String {
        switch self {
        case .image(let image):
            let source = imageSource?(image.source) ?? image.source
            var tag = "<img src=\"\(HTMLEntities.escapeAttribute(source))\" alt=\"\(HTMLEntities.escapeAttribute(image.alt))\""
            if let title = image.title {
                tag += " title=\"\(HTMLEntities.escapeAttribute(title))\""
            }
            if let width = image.width {
                tag += " width=\"\(width)\""
            }
            if let height = image.height {
                tag += " height=\"\(height)\""
            }
            return tag + ">"
        case .softBreak:
            return "\n"
        case .hardBreak:
            return "<br>\n"
        case .footnoteReference(let label):
            return HTMLEntities.escapeText(InlineSerializer.footnoteReference(label))
        default:
            return HTMLEntities.escapeText(text)
        }
    }
}
