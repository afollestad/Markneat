import cmark_gfm
import cmark_gfm_extensions
import Foundation

/// A parsed cmark-gfm tree, freed when the last reference goes away.
///
/// Parsing is configured once here so the block parse and the per-block inline parse agree: GFM tables, task lists,
/// strikethrough, and autolinks on; smart punctuation and footnotes off (`Sources/MarkneatKit/AGENTS.md`).
final class CMarkTree {
    let root: CMarkNode
    private let node: UnsafeMutablePointer<cmark_node>

    private static let extensionNames = ["table", "strikethrough", "tasklist", "autolink"]

    /// Parses `bytes` as a document.
    init(parsing bytes: ArraySlice<UInt8>) {
        let parser = Self.makeParser()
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

    /// Runs cmark's inline parser on one block's content, as on a paragraph it found in a document. The content is
    /// never block-parsed again, so a line the document read as text (`***`, `# x`, a lazy `===`) stays text.
    /// `definitions` are reference definitions, as written, that the content's links may use.
    init(parsingInlines content: [UInt8], definitions: [[UInt8]]) {
        let parser = Self.makeParser()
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

    private static func makeParser() -> UnsafeMutablePointer<cmark_parser> {
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else {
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
    var isBlock: Bool { (Int(type.rawValue) & Int(CMARK_NODE_TYPE_MASK)) == Int(CMARK_NODE_TYPE_BLOCK) }

    var children: [CMarkNode] {
        var result: [CMarkNode] = []
        var child = cmark_node_first_child(pointer)
        while let current = child {
            result.append(CMarkNode(pointer: current))
            child = cmark_node_next(current)
        }
        return result
    }

    var firstChild: CMarkNode? { cmark_node_first_child(pointer).map(CMarkNode.init) }
    /// A code span's opening backticks, which its reported start comes after.
    var backtickCount: Int { Int(cmark_node_get_backtick_count(pointer)) }

    /// 1-based line and column (in bytes) where the node starts and ends.
    var startLine: Int { Int(cmark_node_get_start_line(pointer)) }
    var startColumn: Int { Int(cmark_node_get_start_column(pointer)) }
    var endLine: Int { Int(cmark_node_get_end_line(pointer)) }
    var endColumn: Int { Int(cmark_node_get_end_column(pointer)) }

    var literal: String { cmark_node_get_literal(pointer).map { String(cString: $0) } ?? "" }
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
