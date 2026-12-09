import cmark_gfm
import cmark_gfm_extensions
import Foundation

/// A parsed cmark-gfm tree, freed when the last reference goes away.
///
/// Parsing is configured once here so the block parse and the per-block inline parse agree: GFM tables, task lists,
/// strikethrough, and autolinks on; smart punctuation off (`makeParser`), and footnotes off in the
/// document's parse, whose definitions cmark would make containers: they stay raw leaves, their later blocks folded in
/// (`BlockWalker+Footnotes.swift`), their labels read apart (`MarkdownDocument.footnoteLabels(of:in:)`). A block's
/// inline parse turns them on where it names a defined label (`InlineParser.namesFootnote(in:references:)`), for its
/// markers.
final class CMarkTree {
    let root: CMarkNode
    private let node: UnsafeMutablePointer<cmark_node>

    private static let extensionNames = ["table", "strikethrough", "tasklist", "autolink"]

    /// Parses `bytes` as a document; with `footnotes`, reading footnote definitions as cmark-gfm's footnote option does,
    /// which only `CMarkFootnotes` asks for: the document parse leaves it off.
    init(parsing bytes: ArraySlice<UInt8>, footnotes: Bool = false) {
        let parser = Self.makeParser(options: footnotes ? CMARK_OPT_FOOTNOTES : CMARK_OPT_DEFAULT)
        defer { cmark_parser_free(parser) }
        bytes.withUnsafeBufferPointer { buffer in
            buffer.baseAddress?.withMemoryRebound(to: CChar.self, capacity: buffer.count) { pointer in
                cmark_parser_feed(parser, pointer, buffer.count)
            }
        }
        guard let finished = cmark_parser_finish(parser) else {
            preconditionFailure("cmark returned no document")
        }
        node = finished
        root = CMarkNode(pointer: finished)
    }

    /// Runs cmark's inline parser on one block's content, as on a paragraph it found in a document, its NULs read as
    /// cmark's block parser reads them (`CMarkInput`). The content is never block-parsed again, so a line the document
    /// read as text (`***`, `# x`, a lazy `===`) stays text.
    /// `definitions` are reference definitions, as written, that the content's links may use.
    ///
    /// `textOnly` (`InlineParser.displayText`) skips the passes that leave the text as it was, a third of a long
    /// paragraph's parse: merging neighboring text nodes, and the autolink extension's search for addresses, which
    /// wraps one it finds in a link of the same text. The tree is good only for its text.
    ///
    /// `footnotes` reads `[^label]` as a footnote reference wherever cmark-gfm's footnote option does, defined or not
    /// (the document's parse turns undefined ones back to text; this one leaves that to `InlineBuilder`). cmark reads the
    /// option from the parser, not from the inline parse's own options.
    init(parsingInlines input: CMarkInput, definitions: [[UInt8]], textOnly: Bool = false, footnotes: Bool = false) {
        let content = input.bytes
        let parser = Self.makeParser(options: footnotes ? CMARK_OPT_FOOTNOTES : CMARK_OPT_DEFAULT)
        defer { cmark_parser_free(parser) }
        let mem = cmark_get_default_mem_allocator()
        guard let refmap = cmark_reference_map_new(mem), let paragraph = cmark_node_new_with_mem(CMARK_NODE_PARAGRAPH, mem) else {
            preconditionFailure("cmark couldn't allocate")
        }
        defer { cmark_map_free(refmap) }
        // cmark's cap on text that reference links may expand to, which keeps a hostile document linear.
        refmap.pointee.max_ref_size = max(content.count, 100_000)
        definitions.forEach { CMarkReferences.add($0, to: refmap) }
        paragraph.pointee.start_line = 1
        paragraph.pointee.start_column = 1
        content.withUnsafeBufferPointer { buffer in
            cmark_strbuf_put(&paragraph.pointee.content, buffer.baseAddress, bufsize_t(buffer.count))
        }
        cmark_manage_extensions_special_characters(parser, 1)
        cmark_parse_inlines(parser, paragraph, refmap, CMARK_OPT_DEFAULT)
        cmark_manage_extensions_special_characters(parser, 0)
        guard !textOnly else {
            node = paragraph
            root = CMarkNode(pointer: paragraph)
            return
        }
        cmark_consolidate_text_nodes(paragraph)
        // Some extensions finish after the parse, as `cmark_parser_finish` lets them (autolink finds email addresses).
        var extensions = parser.pointee.syntax_extensions
        while let item = extensions {
            if let syntaxExtension = item.pointee.data?.assumingMemoryBound(to: cmark_syntax_extension.self),
               let postprocess = syntaxExtension.pointee.postprocess_func {
                _ = postprocess(syntaxExtension, parser, paragraph)
            }
            extensions = item.pointee.next
        }
        node = paragraph
        root = CMarkNode(pointer: paragraph)
    }

    deinit {
        cmark_node_free(node)
    }

    /// Never pass `CMARK_OPT_SMART`, here or to `cmark_parse_inlines`: it rewrites quotes and dashes in the text cmark
    /// reports, changing the bytes of documents nobody edited.
    private static func makeParser(options: Int32 = CMARK_OPT_DEFAULT) -> UnsafeMutablePointer<cmark_parser> {
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser = cmark_parser_new(options) else {
            preconditionFailure("cmark couldn't allocate a parser")
        }
        for name in extensionNames {
            if let syntaxExtension = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, syntaxExtension)
            }
        }
        return parser
    }

    /// The HTML cmark renders for `node`, which must belong to this tree.
    func html(of node: CMarkNode) -> String {
        guard let rendered = cmark_render_html(node.pointer, CMARK_OPT_DEFAULT, nil) else {
            return ""
        }
        defer { free(rendered) }
        return String(cString: rendered)
    }
}

/// A node in a `CMarkTree`, valid only while its tree is alive.
struct CMarkNode {
    let pointer: UnsafeMutablePointer<cmark_node>

    var type: cmark_node_type { cmark_node_get_type(pointer) }
    /// The extension-aware type name, such as `table`, `table_row`, `strikethrough`, or `tasklist`.
    var typeName: String { String(cString: cmark_node_get_type_string(pointer)) }
    var isCodeBlock: Bool { type == CMARK_NODE_CODE_BLOCK }
    /// A footnote's definition, which only a parse with footnotes on reads (`typeName` names none).
    var isFootnoteDefinition: Bool { type == CMARK_NODE_FOOTNOTE_DEFINITION }
    /// A footnote's reference, which only an inline parse with footnotes on reads. Its literal can be read past its
    /// bytes (cmark-gfm copies the label from the first node after `[` by the columns it spans), so only its position
    /// is read.
    var isFootnoteReference: Bool { type == CMARK_NODE_FOOTNOTE_REFERENCE }
    var isBlock: Bool { (Int(type.rawValue) & Int(CMARK_NODE_TYPE_MASK)) == Int(CMARK_NODE_TYPE_BLOCK) }

    var children: [CMarkNode] {
        firstChild?.throughLastSibling ?? []
    }

    /// This node and each sibling after it, in order.
    var throughLastSibling: [CMarkNode] {
        var result: [CMarkNode] = []
        var node: CMarkNode? = self
        while let current = node {
            result.append(current)
            node = current.next
        }
        return result
    }

    /// Whether more than `limit` nodes nest one inside another below this one (`*x*` in a paragraph is one), read in a
    /// loop: what it guards reads the tree recursively.
    func nestsDeeper(than limit: Int) -> Bool {
        var depth = 0
        var node = firstChild
        while let current = node {
            if let child = current.firstChild {
                depth += 1
                guard depth <= limit else {
                    return true
                }
                node = child
                continue
            }
            var climbing = current
            while climbing.next == nil {
                guard depth > 0, let parent = climbing.parent else {
                    return false
                }
                depth -= 1
                climbing = parent
            }
            node = climbing.next
        }
        return false
    }

    /// Nodes sit wherever the allocator put them, so reading each costs a cache miss: reading a 10 MB paragraph's
    /// hundreds of thousands all again takes milliseconds each time, so walks read them once where they can.
    var firstChild: CMarkNode? { cmark_node_first_child(pointer).map(CMarkNode.init) }
    var next: CMarkNode? { cmark_node_next(pointer).map(CMarkNode.init) }
    var parent: CMarkNode? { cmark_node_parent(pointer).map(CMarkNode.init) }
    /// A code span's opening backticks, which its reported start comes after.
    var backtickCount: Int { Int(cmark_node_get_backtick_count(pointer)) }

    /// 1-based line and column (in bytes) where the node starts and ends.
    var startLine: Int { Int(cmark_node_get_start_line(pointer)) }
    var startColumn: Int { Int(cmark_node_get_start_column(pointer)) }
    var endLine: Int { Int(cmark_node_get_end_line(pointer)) }
    var endColumn: Int { Int(cmark_node_get_end_column(pointer)) }

    /// A text, code span, or inline HTML node's literal is read from the node's own bytes, up to any NUL, as
    /// `cmark_node_get_literal` gives it: that copies it into a C string first, a second allocation for each of the
    /// hundreds of thousands of nodes a 10 MB paragraph holds.
    var literal: String {
        switch type {
        case CMARK_NODE_TEXT, CMARK_NODE_CODE, CMARK_NODE_HTML_INLINE:
            let chunk = pointer.pointee.as.literal
            guard let data = chunk.data, chunk.len > 0 else {
                return ""
            }
            let length = memchr(data, 0, Int(chunk.len)).map { UnsafeRawPointer($0) - UnsafeRawPointer(data) } ?? Int(chunk.len)
            return String(utf8: UnsafeBufferPointer(start: data, count: length))
        default:
            return cmark_node_get_literal(pointer).map { String(cString: $0) } ?? ""
        }
    }
    var url: String { cmark_node_get_url(pointer).map { String(cString: $0) } ?? "" }
    var title: String { cmark_node_get_title(pointer).map { String(cString: $0) } ?? "" }
    var headingLevel: Int { Int(cmark_node_get_heading_level(pointer)) }
    /// Whether a heading is underlined (`===`/`---`) rather than `#`-prefixed. Read from cmark's node, because its
    /// reported line span can't tell: a closed setext heading often reports one line too many.
    var isSetextHeading: Bool { pointer.pointee.as.heading.setext }
    var fenceInfo: String { cmark_node_get_fence_info(pointer).map { String(cString: $0) } ?? "" }

    /// The fence's length and character for a fenced code block, or `nil` for an indented one.
    var fence: (length: Int, character: UInt8)? {
        var length: Int32 = 0
        var offset: Int32 = 0
        var character: CChar = 0
        guard cmark_node_get_fenced(pointer, &length, &offset, &character) != 0 else {
            return nil
        }
        return (Int(length), UInt8(bitPattern: character))
    }

    var listIsOrdered: Bool { cmark_node_get_list_type(pointer) == CMARK_ORDERED_LIST }
    var listStart: Int { Int(cmark_node_get_list_start(pointer)) }
    var listUsesParenthesis: Bool { cmark_node_get_list_delim(pointer) == CMARK_PAREN_DELIM }
    var listIsTight: Bool { cmark_node_get_list_tight(pointer) != 0 }
    /// For a list item, the columns from its parent's content to its own (cmark's marker offset plus padding): the
    /// indent its continuation lines need, and exactly what the marker and its spaces span on its first line.
    var listItemContentIndent: Int { Int(pointer.pointee.as.list.marker_offset + pointer.pointee.as.list.padding) }
    var isTaskItem: Bool { typeName == "tasklist" }
    var taskIsChecked: Bool { cmark_gfm_extensions_get_tasklist_item_checked(pointer) }

    var tableAlignments: [TableShape.Alignment] {
        let columns = Int(cmark_gfm_extensions_get_table_columns(pointer))
        guard let alignments = cmark_gfm_extensions_get_table_alignments(pointer) else {
            return Array(repeating: .none, count: columns)
        }
        return (0..<columns).map { column in
            switch alignments[column] {
            case UInt8(ascii: "l"):
                .left
            case UInt8(ascii: "c"):
                .center
            case UInt8(ascii: "r"):
                .right
            default:
                .none
            }
        }
    }

    var isTableHeaderRow: Bool { cmark_gfm_extensions_get_table_row_is_header(pointer) != 0 }
}

/// Text as cmark's inline and reference parsers take it: each NUL as U+FFFD. Its block parser reads one so before they
/// run (as CommonMark asks), and they assert on one that gets past, in release builds too; text Markneat hands them
/// itself (a block's content, a definition) can hold one past the 8 KB `TextDecoder` checks.
struct CMarkInput {
    /// The bytes to parse.
    let bytes: [UInt8]
    /// The text as written: `bytes` themselves when it held no NUL.
    private let text: [UInt8]
    /// Where each NUL's U+FFFD starts in `bytes`, in order.
    private let replaced: [Int]

    init<Text: Collection<UInt8>>(_ text: Text) {
        let written = Array(text)
        self.text = written
        guard written.withUnsafeBytes({ memchr($0.baseAddress, 0, $0.count) }) != nil else {
            bytes = written
            replaced = []
            return
        }
        var bytes: [UInt8] = []
        var replaced: [Int] = []
        bytes.reserveCapacity(written.count + 16)
        for byte in written {
            if byte == 0 {
                replaced.append(bytes.count)
                bytes += [0xEF, 0xBF, 0xBD]
            } else {
                bytes.append(byte)
            }
        }
        self.bytes = bytes
        self.replaced = replaced
    }

    /// `bytes[range]` as written, each NUL back where its U+FFFD is. Ranges that meet in `bytes` meet here too, so runs
    /// that cover `bytes` cover the text.
    func original(_ range: Range<Int>) -> ArraySlice<UInt8> {
        text[writtenOffset(of: range.lowerBound)..<writtenOffset(of: range.upperBound)]
    }

    /// Where `offset` in `bytes` falls in the text as written. One inside a NUL's U+FFFD falls just past the NUL.
    func writtenOffset(of offset: Int) -> Int {
        let before = count { $0.element < offset }
        guard before > 0 else {
            return offset
        }
        // Each U+FFFD before it stands for one byte, not three; one it's inside of ends where its NUL does.
        return max(offset, replaced[before - 1] + 3) - 2 * before
    }

    /// Where `offset` in the text as written falls in `bytes`: a NUL's offset at the start of its U+FFFD.
    func offset(ofWritten offset: Int) -> Int {
        // The NUL at `replaced[index]` is at `replaced[index] - 2 * index` as written.
        offset + 2 * count { $0.element - 2 * $0.offset < offset }
    }

    /// How many U+FFFDs, from the first, `isBefore` holds for (each it holds for comes before every one it doesn't),
    /// found by halves.
    private func count(where isBefore: ((offset: Int, element: Int)) -> Bool) -> Int {
        var low = 0
        var high = replaced.count
        while low < high {
            let middle = (low + high) / 2
            if isBefore((middle, replaced[middle])) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
