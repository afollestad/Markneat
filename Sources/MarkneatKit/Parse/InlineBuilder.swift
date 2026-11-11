import cmark_gfm
import Foundation

/// Builds `InlineContent` from a cmark paragraph's inline nodes.
///
/// Each top-level node becomes one origin (an HTML open tag, the nodes up to its matching close tag, and the close tag
/// together count as one), and origins partition the content's bytes, so writing every origin's source back reproduces
/// the block exactly. A style span always lies entirely inside one origin.
struct InlineBuilder {
    let content: [UInt8]
    let lineStarts: [Int]
    private var text = ""
    private var length = 0
    private var spans: [InlineSpan] = []
    private var origins: [InlineOrigin] = []

    init(content: [UInt8], lineStarts: [Int]) {
        self.content = content
        self.lineStarts = lineStarts
    }

    var result: InlineContent {
        InlineContent(text: text, spans: spans.sorted { $0.range.lowerBound < $1.range.lowerBound }, origins: origins)
    }

    mutating func build(_ paragraph: CMarkNode) {
        let children = paragraph.children
        let pairs = Self.htmlPairs(children)
        var units: [(nodes: Range<Int>, sourceStart: Int)] = []
        var index = 0
        while index < children.count {
            let end = (pairs[index] ?? index) + 1
            let start = units.isEmpty ? 0 : unitStart(of: children[index], after: units[units.count - 1].sourceStart)
            units.append((index..<end, start))
            index = end
        }
        let starts = units.map(\.sourceStart)
        let originsValid = zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 } && (starts.last ?? 0) <= content.count
        var openTags: [Int: (start: Int, tag: HTMLTag)] = [:]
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
        let children = node.children
        let pairs = Self.htmlPairs(children)
        var openTags: [Int: (start: Int, tag: HTMLTag)] = [:]
        for (index, child) in children.enumerated() {
            appendSibling(child, index: index, pairs: pairs, openTags: &openTags)
        }
    }

    /// Appends one node of a sibling list, where `pairs` maps each matched HTML open tag to its close tag and
    /// `openTags` tracks each open tag and where it began in the display text.
    private mutating func appendSibling(
        _ node: CMarkNode,
        index: Int,
        pairs: [Int: Int],
        openTags: inout [Int: (start: Int, tag: HTMLTag)]
    ) {
        guard node.type == CMARK_NODE_HTML_INLINE, let tag = HTMLTag(node.literal.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            append(node)
            return
        }
        if pairs[index] != nil {
            openTags[index] = (length, tag)
        } else if let open = pairs.first(where: { $0.value == index })?.key, let opened = openTags.removeValue(forKey: open) {
            if let style = Self.style(forOpenTag: opened.tag) {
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
            appendSpan(node.literal, .code(backticks: max(run(of: UInt8(ascii: "`"), at: node), 1)))
        case CMARK_NODE_EMPH:
            wrap(node, .emphasis(delimiter(of: node)))
        case CMARK_NODE_STRONG:
            wrap(node, .strong(delimiter(of: node)))
        case CMARK_NODE_LINK:
            wrap(node, .link(linkSpec(of: node)))
        case CMARK_NODE_IMAGE:
            let alt = plainText(of: node)
            let title = node.title.isEmpty ? nil : node.title
            appendSpan("\u{FFFC}", .image(ImageSpec(source: node.url, alt: alt, title: title)))
        default:
            if node.typeName == "strikethrough" {
                wrap(node, .strikethrough(.tilde(count: max(run(of: UInt8(ascii: "~"), at: node), 1))))
            } else {
                appendSpan(sourceText(of: node), .raw)
            }
        }
    }

    private mutating func wrap(_ node: CMarkNode, _ style: InlineStyle) {
        let start = length
        appendChildren(of: node)
        spans.append(InlineSpan(start..<length, style))
    }

    private mutating func appendText(_ string: String) {
        text += string
        length += string.utf16.count
    }

    private mutating func appendSpan(_ string: String, _ style: InlineStyle) {
        let start = length
        appendText(string)
        spans.append(InlineSpan(start..<length, style))
    }
}

extension InlineBuilder {
    // MARK: Source positions

    /// Where a top-level node's source starts. GFM's autolink extension reports its links' columns 0-based (bare
    /// `www.` links) or as offsets into the whole paragraph (bare URLs), so a link that doesn't start with `[` or `<`
    /// where its column points is found by its text instead, after the previous unit's start.
    func unitStart(of node: CMarkNode, after previous: Int) -> Int {
        let reported = offset(of: node)
        let startsWithBracket = reported < content.count && (content[reported] == UInt8(ascii: "[") || content[reported] == UInt8(ascii: "<"))
        guard node.type == CMARK_NODE_LINK, !startsWithBracket else {
            return reported
        }
        let text = Array(plainText(of: node).utf8)
        guard !text.isEmpty, previous + 1 <= content.count - text.count else {
            return reported
        }
        for start in (previous + 1)...(content.count - text.count) where content[start..<(start + text.count)].elementsEqual(text) {
            return start
        }
        return reported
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

    /// A hard break's style, read from the end of the line it breaks: cmark positions the break node at the line
    /// ending rather than at the `\\` or the spaces.
    func hardBreakStyle(of node: CMarkNode) -> HardBreakStyle {
        let line = min(max(node.startLine, 1), lineStarts.count) - 1
        let lineEnd = line + 1 < lineStarts.count ? lineStarts[line + 1] - 1 : content.count
        return lineEnd > 0 && content[lineEnd - 1] == UInt8(ascii: "\\") ? .backslash : .spaces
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
        switch paired {
        case .strong:
            return .strong(.html(tag: tag.name))
        case .emphasis:
            return .emphasis(.html(tag: tag.name))
        case .strikethrough:
            return .strikethrough(.html(tag: tag.name))
        case .underline:
            return .underline(tag: tag.name)
        case .code:
            return .code(backticks: 0)
        case .link:
            return .link(LinkSpec(destination: tag.value(of: "href") ?? "", title: tag.value(of: "title"), form: .html))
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
