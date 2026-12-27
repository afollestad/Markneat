import cmark_gfm
import Foundation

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

    /// Where a link's, image's or footnote reference's source ends, as its position says, when it opens with its `[` or
    /// `![` there (whose positions cmark-gfm reports right); `nil` for anything else.
    func positionedEnd(of node: CMarkNode) -> Int? {
        guard node.type == CMARK_NODE_LINK || node.type == CMARK_NODE_IMAGE || node.isFootnoteReference, node.startLine > 0, node.endLine > 0 else {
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
        // By bytes: a mark at either end of the text joins the bracket beside it into one `Character`.
        if source.utf8.first != UInt8(ascii: "[") {
            return LinkSpec(destination: node.url, title: title, form: .autolink)
        }
        // Its end tells, not `](`, which an image in its text holds too.
        if source.utf8.last == UInt8(ascii: ")") {
            return LinkSpec(destination: node.url, title: title, form: .inline)
        }
        return LinkSpec(destination: node.url, title: title, form: .reference(label: Self.referenceLabel(in: source)))
    }

    /// The label of a reference link's source: `[text][label]` → `label`; `[text][]` and `[text]` → `text`.
    static func referenceLabel(in source: String) -> String {
        let bytes = Data(source.utf8)
        guard bytes.last == UInt8(ascii: "]") else {
            return source
        }
        let split = bytes.range(of: Data("][".utf8), options: .backwards)
        let label = split.map { bytes[$0.upperBound...].dropLast() } ?? Data()
        let text = split.map { bytes[..<$0.lowerBound] } ?? bytes.dropLast()
        return String(utf8: Array(label.isEmpty ? text.dropFirst() : label))
    }
}
