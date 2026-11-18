import Foundation

/// A document as HTML: what the clipboard offers other apps alongside the Markdown, and what export builds on.
///
/// Lists, quotes, and tables are built from the leaves' containers and rows; front matter and reference definitions,
/// which no Markdown renderer shows, are left out. Inline HTML the editor shows as source stays text here too, so a
/// paste looks as the copy did.
public enum HTMLRenderer {
    /// The blocks of `document` as an HTML fragment, each image's source passed through `imageSource` when there is one
    /// (export points them at copies beside the page), in images and in HTML blocks' `<img>` tags alike.
    public static func html(of document: MarkdownDocument, imageSource: ((String) -> String)? = nil) -> String {
        var writer = HTMLBlockWriter(imageSource: imageSource, references: document.references)
        for (index, leaf) in document.leaves.enumerated() {
            writer.write(leaf, content: document.content(at: index))
        }
        writer.finish()
        return writer.output
    }

    /// `html(of:)` as a whole page, as the pasteboard's HTML: the charset keeps non-ASCII text readable in every app.
    public static func page(of document: MarkdownDocument) -> String {
        "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"></head><body>\n" + html(of: document) + "</body></html>\n"
    }

    /// One block's inline content as HTML.
    static func inline(_ content: InlineContent, imageSource: ((String) -> String)? = nil) -> String {
        InlineHTMLWriter(content: content, imageSource: imageSource).html()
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

    let imageSource: ((String) -> String)?
    /// The document's link definitions, for a definition an edit left unfinished, shown as the paragraph the file reads.
    let references: ReferenceTable
    var output = ""
    private var open: [Open] = []
    private var table: UInt64?
    private var inBody = false
    /// A task item just opened, whose box goes before its first block's text.
    private var pendingTask: Bool?

    init(imageSource: ((String) -> String)?, references: ReferenceTable) {
        self.imageSource = imageSource
        self.references = references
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
            let html = HTMLRenderer.inline(content.asInline, imageSource: imageSource)
            // A tight list's paragraphs aren't paragraphs of their own, as CommonMark renders them.
            if leaf.containers.listItem?.isTight == true, case .item = open.last {
                output += html + "\n"
            } else {
                output += "<p>" + html + "</p>\n"
            }
        case .heading(let level, _):
            writePendingTask()
            output += "<h\(level)>" + HTMLRenderer.inline(content.asInline, imageSource: imageSource) + "</h\(level)>\n"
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
            output += (imageSource.map { HTMLRenderer.rewritingImages(in: content.asText, $0) } ?? content.asText) + "\n"
        case .raw(let reason):
            if reason != .referenceDefinition {
                output += "<pre>" + HTMLEntities.escapeText(content.asText) + "</pre>\n"
            }
        case .frontMatter, .empty:
            break
        }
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
            html += "<\(element)\(align)>" + HTMLRenderer.inline(cell, imageSource: imageSource) + "</\(element)>"
        }
        output += html + (isHeader ? "</tr>\n</thead>\n" : "</tr>\n")
    }
}

/// Writes inline content as properly nested HTML: styles that overlap are closed and reopened where they cross.
private struct InlineHTMLWriter {
    let content: InlineContent
    let imageSource: ((String) -> String)?

    func html() -> String {
        let units = Array(content.text.utf16)
        let atoms = content.spans.filter(\.style.isAtom).sorted { $0.range.lowerBound < $1.range.lowerBound }
        let wrappers = content.spans.filter { !$0.style.isAtom && !$0.range.isEmpty }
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
            // Outer spans first: the one starting earlier, then the longer one.
            let active = wrappers.filter { $0.range.lowerBound <= start && $0.range.upperBound >= end }
                .sorted { ($0.range.lowerBound, -$0.range.upperBound) < ($1.range.lowerBound, -$1.range.upperBound) }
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
                    output += atom.style.atomHTML(text: String(decoding: units[atom.range], as: UTF16.self), imageSource: imageSource)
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

private extension InlineStyle {
    /// A run written as a whole, in place of its text.
    var isAtom: Bool {
        switch self {
        case .image, .softBreak, .hardBreak, .raw:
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

    /// An atom's HTML: raw source stays text, as the editor shows it.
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
        default:
            return HTMLEntities.escapeText(text)
        }
    }
}
