import cmark_gfm
import Foundation

/// Builds `InlineContent` from a cmark paragraph's inline nodes.
///
/// Each top-level node becomes one origin (an HTML open tag, the nodes up to its matching close tag, and the close tag
/// together count as one), and origins partition the content's bytes, so writing every origin's source back reproduces
/// the block exactly (a NUL as the U+FFFD cmark read, `CMarkInput`). A style span always lies entirely inside one origin.
struct InlineBuilder {
    let content: [UInt8]
    /// Line starts as cmark counts them (`InlineParser.lineLayout(of:in:)`).
    let lineStarts: [Int]
    /// Each break's line ending, or `nil` when the content's line endings couldn't be matched to its breaks.
    let breaks: [UnsafeMutablePointer<cmark_node>: Int]?
    /// Whether only the display text is built (`init(textOf:)`): no spans or origins, and no line layout to place a node
    /// by, so what reads a position (a delimiter, a link's form, a node shown as its source) runs only in full mode. A
    /// hard break's style, read from `breaks`, comes out a backslash nothing uses.
    private let textOnly: Bool
    /// Whether a text-only build met a node it shows as its source (`[](url)`), which only the line layout places: its
    /// text is missing that node's, and the whole content has to be built instead.
    private(set) var needsSource = false
    private(set) var text = ""
    /// Where a text-only build's text shows source as written: the whole build's `.raw` spans, which a word count skips
    /// (`InlineParser.wordText`).
    private(set) var rawRanges: [Range<Int>] = []
    private var length = 0
    private var spans: [InlineSpan] = []
    private var origins: [InlineOrigin] = []

    init(content: [UInt8], lineStarts: [Int], breaks: [UnsafeMutablePointer<cmark_node>: Int]?) {
        self.content = content
        self.lineStarts = lineStarts
        self.breaks = breaks
        textOnly = false
    }

    /// Builds only `content`'s display text, the same as `result.text` would be unless `needsSource`.
    init(textOf content: [UInt8]) {
        self.content = content
        lineStarts = []
        breaks = nil
        textOnly = true
    }

    var result: InlineContent {
        InlineContent(text: text, spans: spans.sorted { $0.range.lowerBound < $1.range.lowerBound }, origins: origins)
    }

    mutating func build(_ paragraph: CMarkNode) {
        guard !textOnly else {
            // The text is the children's in order, as each unit below appends its own.
            appendChildren(of: paragraph)
            return
        }
        let children = paragraph.children
        let pairs = Self.htmlPairs(children)
        var units: [(nodes: Range<Int>, sourceStart: Int)] = []
        var index = 0
        while index < children.count {
            // An empty text node at the end (one cmark's email autolinking leaves, with no position) has no text and no
            // source: it goes with the run before.
            if Self.isEmptyText(children[index]), index + 1 == children.count, !units.isEmpty {
                units[units.count - 1].nodes = units[units.count - 1].nodes.lowerBound..<(index + 1)
                index += 1
                continue
            }
            let first = index
            // An empty text node (the spaces cmark trims before a break, left after emphasis or code) has no text of
            // its own: it goes with the next node, so a break's source keeps every space that makes it.
            while index + 1 < children.count, Self.isEmptyText(children[index]) {
                index += 1
            }
            let end = (pairs[index] ?? index) + 1
            var start = 0
            if let last = units.last {
                // A link's or image's own position covers its destination, which can hold the address too.
                let leastEnd = max(
                    last.sourceStart + children[last.nodes].reduce(0) { $0 + leastSourceLength(of: $1) },
                    children[last.nodes].compactMap { positionedEnd(of: $0) }.max() ?? 0
                )
                start = unitStart(of: children[index], after: last.sourceStart, notBefore: leastEnd)
            }
            if let last = units.last, children[index].type == CMARK_NODE_TEXT, children[index].startLine == 0,
               children[last.nodes.upperBound - 1].type == CMARK_NODE_LINK {
                // The text GFM's email autolinking splits off after an address has no position (and its entities are
                // decoded, so it can't be found by its text): it starts where the address ends.
                start = last.sourceStart + plainText(of: children[last.nodes.upperBound - 1]).utf8.count
            }
            units.append((first..<end, start))
            index = end
        }
        let starts = units.map(\.sourceStart)
        // Breaks that couldn't be placed leave the runs around them without a known source.
        let originsValid = breaks != nil && zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 }
            && (starts.last ?? 0) <= content.count
        var openTags: [Int: OpenTag] = [:]
        for (unitIndex, unit) in units.enumerated() {
            let displayStart = length
            for nodeIndex in unit.nodes {
                appendSibling(children[nodeIndex], index: nodeIndex, pairs: pairs, openTags: &openTags)
            }
            if originsValid {
                let sourceEnd = unitIndex + 1 < units.count ? units[unitIndex + 1].sourceStart : content.count
                let source = String(utf8: content[unit.sourceStart..<sourceEnd])
                origins.append(InlineOrigin(displayRange: displayStart..<length, source: source))
            }
        }
    }

    // MARK: Nodes

    private mutating func appendChildren(of node: CMarkNode) {
        var first = node.firstChild
        if textOnly {
            // Each node read once (`CMarkNode.firstChild`), up to any inline HTML, whose tags pair only among those
            // after: none before it can pair.
            while let child = first, child.type != CMARK_NODE_HTML_INLINE {
                append(child)
                first = child.next
            }
        }
        let children = first?.throughLastSibling ?? []
        let pairs = Self.htmlPairs(children)
        var openTags: [Int: OpenTag] = [:]
        for (index, child) in children.enumerated() {
            appendSibling(child, index: index, pairs: pairs, openTags: &openTags)
        }
    }

    /// Appends one node of a sibling list, where `pairs` maps each matched HTML open tag to its close tag and
    /// `openTags` tracks each open tag and where it began in the display text, by its close tag's index: a close tag
    /// finds its own at once, where searching `pairs` for it took time in the square of a paragraph's tags.
    private mutating func appendSibling(
        _ node: CMarkNode,
        index: Int,
        pairs: [Int: Int],
        openTags: inout [Int: OpenTag]
    ) {
        guard node.type == CMARK_NODE_HTML_INLINE, let tag = HTMLTag(node.literal.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            append(node)
            return
        }
        if let close = pairs[index] {
            openTags[close] = OpenTag(start: length, tag: tag, literal: node.literal)
        } else if let opened = openTags.removeValue(forKey: index) {
            if opened.start == length {
                // A pair around nothing (an `<a name>` anchor) would be an empty span, which no edit can keep in
                // place; shown as the HTML it is, it survives one.
                appendSpan(opened.literal, .raw)
                appendSpan(node.literal, .raw)
            } else if !textOnly, let style = Self.style(forOpenTag: opened.tag) {
                spans.append(InlineSpan(opened.start..<length, style))
            }
        } else if tag.name == "br", !tag.isClosing {
            appendSpan("\u{2028}", .hardBreak(.html(node.literal)))
        } else if tag.name == "img", !tag.isClosing {
            appendSpan("\u{FFFC}", .image(Self.imageSpec(from: tag)))
        } else {
            appendSpan(node.literal, .raw)
        }
    }

    private mutating func append(_ node: CMarkNode) {
        switch node.type {
        case CMARK_NODE_TEXT:
            appendText(node.literal)
        case CMARK_NODE_SOFTBREAK:
            appendSpan(" ", .softBreak)
        case CMARK_NODE_LINEBREAK:
            appendSpan("\u{2028}", .hardBreak(hardBreakStyle(of: node)))
        case CMARK_NODE_CODE:
            appendSpan(node.literal, .code(backticks: max(node.backtickCount, 1)))
        case CMARK_NODE_EMPH:
            wrap(node) { .emphasis($0.delimiter(of: node)) }
        case CMARK_NODE_STRONG:
            wrap(node) { .strong($0.delimiter(of: node)) }
        case CMARK_NODE_LINK:
            wrap(node) { .link($0.linkSpec(of: node)) }
        case CMARK_NODE_IMAGE:
            let alt = plainText(of: node)
            let title = node.title.isEmpty ? nil : node.title
            appendSpan("\u{FFFC}", .image(ImageSpec(source: node.url, alt: alt, title: title)))
        default:
            if node.typeName == "strikethrough" {
                wrap(node) { .strikethrough(.tilde(count: max($0.run(of: UInt8(ascii: "~"), at: node), 1))) }
            } else if node.type == CMARK_NODE_HTML_INLINE {
                // Its literal is its source exactly; positions cmark adjusts for one spanning lines end a byte short.
                appendSpan(node.literal, .raw)
            } else {
                appendSource(of: node)
            }
        }
    }

    /// Appends `node`'s children under the style `style` gives, which reads the node's source, so a text-only build
    /// never asks for it.
    private mutating func wrap(_ node: CMarkNode, _ style: (Self) -> InlineStyle) {
        let start = length
        appendChildren(of: node)
        guard length > start else {
            // Nothing to show (`[](url)`): an empty span can't keep its place through an edit, so it shows as its source.
            appendSource(of: node)
            return
        }
        guard !textOnly else {
            return
        }
        let style = style(self)
        spans.append(InlineSpan(start..<length, style))
    }

    private mutating func appendSource(of node: CMarkNode) {
        guard !textOnly else {
            needsSource = true
            return
        }
        appendSpan(sourceText(of: node), .raw)
    }

    private mutating func appendText(_ string: String) {
        text += string
        length += string.utf16.count
    }

    private mutating func appendSpan(_ string: String, _ style: InlineStyle) {
        let start = length
        appendText(string)
        if !textOnly {
            spans.append(InlineSpan(start..<length, style))
        } else if case .raw = style {
            rawRanges.append(start..<length)
        }
    }
}

extension InlineBuilder {
    // MARK: Source positions

    /// Where a top-level node's source starts. GFM's autolink extension reports its links' columns 0-based (bare
    /// `www.` links) or as offsets into the whole paragraph (bare URLs), or gives none (bare addresses), so a link that
    /// doesn't start with `[` or `<` where its column points is found by its text instead, after the previous unit's
    /// start and no earlier than `leastStart`, the fewest bytes the previous unit's source can take: the address can be
    /// in its text too (`` `me@x.com`me@x.com ``).
    func unitStart(of node: CMarkNode, after previous: Int, notBefore leastStart: Int) -> Int {
        if node.type == CMARK_NODE_CODE {
            return codeStart(of: node)
        }
        if node.type == CMARK_NODE_SOFTBREAK || node.type == CMARK_NODE_LINEBREAK {
            return breakStart(of: node, notBefore: previous + 1)
        }
        let reported = offset(of: node)
        // A node without a position (an address) reports the content's start, whatever is there.
        let startsWithBracket = node.startLine > 0 && reported < content.count
            && (content[reported] == UInt8(ascii: "[") || content[reported] == UInt8(ascii: "<"))
        guard node.type == CMARK_NODE_LINK, !startsWithBracket else {
            return reported
        }
        let text = Array(plainText(of: node).utf8)
        return start(of: text, after: max(previous, leastStart - 1)) ?? start(of: text, after: previous) ?? reported
    }

    /// Where a link's or image's source ends, as its position says, when it opens with its `[` or `![` there (whose
    /// positions cmark-gfm reports right); `nil` for anything else.
    func positionedEnd(of node: CMarkNode) -> Int? {
        guard node.type == CMARK_NODE_LINK || node.type == CMARK_NODE_IMAGE, node.startLine > 0, node.endLine > 0 else {
            return nil
        }
        let start = offset(of: node)
        guard start < content.count, content[start] == UInt8(ascii: "[") || content[start] == UInt8(ascii: "!") else {
            return nil
        }
        let line = min(node.endLine, lineStarts.count) - 1
        return min(lineStarts[line] + node.endColumn, content.count)
    }

    /// The fewest bytes `node`'s source can take, so that the text of a code span or link it shows is behind them: its
    /// characters, each written with a byte or more (an entity decodes to fewer characters than its bytes, though some
    /// to more bytes, `&nGt;`); a line break, one.
    func leastSourceLength(of node: CMarkNode) -> Int {
        switch node.type {
        case CMARK_NODE_TEXT, CMARK_NODE_HTML_INLINE, CMARK_NODE_CODE:
            node.literal.unicodeScalars.count
        case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
            1
        default:
            plainText(of: node).unicodeScalars.count
        }
    }

    /// Where `text` first appears in the content after `previous`.
    private func start(of text: [UInt8], after previous: Int) -> Int? {
        guard !text.isEmpty, previous + 1 <= content.count - text.count else {
            return nil
        }
        return ((previous + 1)...(content.count - text.count)).first { content[$0..<($0 + text.count)].elementsEqual(text) }
    }

    static func isEmptyText(_ node: CMarkNode) -> Bool {
        node.type == CMARK_NODE_TEXT && node.literal.isEmpty
    }

    /// Where a code span's opening backticks start. cmark-gfm positions the node at its text, after them, which would
    /// leave the backticks in the run before: harmless while both runs keep their source, wrong once only one does.
    func codeStart(of node: CMarkNode) -> Int {
        max(offset(of: node) - node.backtickCount, 0)
    }

    /// Where a line break's source starts: its line ending (`breaks`), less the trailing spaces (or the backslash of a
    /// hard break) in front of it, which cmark leaves out of the text before. Unplaced, it's at the end.
    func breakStart(of node: CMarkNode, notBefore lower: Int) -> Int {
        guard let end = breaks?[node.pointer] else {
            return content.count
        }
        var start = end
        // cmark trims spaces and tabs before a line ending from the text before it.
        while start > lower, content[start - 1] == UInt8(ascii: " ") || content[start - 1] == UInt8(ascii: "\t") {
            start -= 1
        }
        if node.type == CMARK_NODE_LINEBREAK, start == end, start > lower, content[start - 1] == UInt8(ascii: "\\") {
            start -= 1
        }
        return start
    }

    /// The node's start as a byte offset into `content`.
    func offset(of node: CMarkNode) -> Int {
        let line = min(max(node.startLine, 1), lineStarts.count) - 1
        return min(lineStarts[line] + max(node.startColumn - 1, 0), content.count)
    }

    /// The node's source, from its start through its inclusive end column.
    func sourceText(of node: CMarkNode) -> String {
        let start = offset(of: node)
        let line = min(max(node.endLine, 1), lineStarts.count) - 1
        let end = min(max(lineStarts[line] + node.endColumn, start), content.count)
        return String(utf8: content[start..<end])
    }

    /// How many `byte`s the node's source starts with: a code span's backticks, a strikethrough's tildes.
    func run(of byte: UInt8, at node: CMarkNode) -> Int {
        content[offset(of: node)...].prefix { $0 == byte }.count
    }

    func delimiter(of node: CMarkNode) -> Delimiter {
        let start = offset(of: node)
        return start < content.count && content[start] == UInt8(ascii: "_") ? .underscore : .asterisk
    }

    /// A hard break's style, read from the bytes before its line ending: spaces, or otherwise a backslash. Unplaced, a
    /// backslash, the form Markneat writes: spaces, which tools trim, would be the riskier guess.
    func hardBreakStyle(of node: CMarkNode) -> HardBreakStyle {
        guard let newline = breaks?[node.pointer], newline > 0 else {
            return .backslash
        }
        return content[newline - 1] == UInt8(ascii: " ") ? .spaces : .backslash
    }

    func linkSpec(of node: CMarkNode) -> LinkSpec {
        let source = sourceText(of: node)
        let title = node.title.isEmpty ? nil : node.title
        if source.hasPrefix("<") || !source.hasPrefix("[") {
            return LinkSpec(destination: node.url, title: title, form: .autolink)
        }
        if source.contains("](") {
            return LinkSpec(destination: node.url, title: title, form: .inline)
        }
        return LinkSpec(destination: node.url, title: title, form: .reference(label: Self.referenceLabel(in: source)))
    }

    /// The label of a reference link's source: `[text][label]` → `label`; `[text][]` and `[text]` → `text`.
    static func referenceLabel(in source: String) -> String {
        guard source.hasSuffix("]") else {
            return source
        }
        if let split = source.range(of: "][", options: .backwards) {
            let label = String(source[split.upperBound..<source.index(before: source.endIndex)])
            if !label.isEmpty {
                return label
            }
            return String(source[source.index(after: source.startIndex)..<split.lowerBound])
        }
        return String(source.dropFirst().dropLast())
    }

    func plainText(of node: CMarkNode) -> String {
        node.children.map { child -> String in
            switch child.type {
            case CMARK_NODE_TEXT, CMARK_NODE_CODE:
                child.literal
            case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
                " "
            default:
                plainText(of: child)
            }
        }.joined()
    }

    // MARK: HTML

    /// Matches HTML open and close tags among siblings, innermost first: open index → close index.
    static func htmlPairs(_ nodes: [CMarkNode]) -> [Int: Int] {
        var pairs: [Int: Int] = [:]
        var stack: [(index: Int, name: String)] = []
        for (index, node) in nodes.enumerated() where node.type == CMARK_NODE_HTML_INLINE {
            guard let tag = HTMLTag(node.literal.trimmingCharacters(in: .whitespacesAndNewlines)),
                  HTMLInlinePairer.pairedStyle(of: tag) != nil, !tag.isSelfClosing else {
                continue
            }
            if !tag.isClosing {
                stack.append((index, tag.name))
            } else if let match = stack.lastIndex(where: { $0.name == tag.name }) {
                pairs[stack[match].index] = index
                stack.removeSubrange(match...)
            }
        }
        return pairs
    }

    static func style(forOpenTag tag: HTMLTag) -> InlineStyle? {
        guard let paired = HTMLInlinePairer.pairedStyle(of: tag) else {
            return nil
        }
        // The name alone, or the whole tag when it carries attributes (`<b class="warn">`), which an edit then keeps.
        let written = tag.source == "<\(tag.name)>" ? tag.name : tag.source
        switch paired {
        case .strong:
            return .strong(.html(tag: written))
        case .emphasis:
            return .emphasis(.html(tag: written))
        case .strikethrough:
            return .strikethrough(.html(tag: written))
        case .underline:
            return .underline(tag: written)
        case .code:
            return .code(backticks: 0)
        case .link:
            return .link(LinkSpec(destination: tag.value(of: "href") ?? "", title: tag.value(of: "title"), form: .html, htmlTag: tag.source))
        }
    }

    static func imageSpec(from tag: HTMLTag) -> ImageSpec {
        ImageSpec(
            source: tag.value(of: "src") ?? "",
            alt: tag.value(of: "alt") ?? "",
            title: tag.value(of: "title"),
            width: tag.value(of: "width").flatMap { Int($0) },
            height: tag.value(of: "height").flatMap { Int($0) },
            htmlTag: tag.source
        )
    }
}

/// An HTML open tag waiting for its close tag: where it began in the display text, and how it was written.
private struct OpenTag {
    let start: Int
    let tag: HTMLTag
    let literal: String
}
