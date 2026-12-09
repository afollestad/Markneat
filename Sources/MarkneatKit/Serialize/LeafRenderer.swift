import Foundation

/// Writes an edited leaf's content as Markdown lines, without container prefixes or line endings.
enum LeafRenderer {
    /// `references`, the document's definitions, decides which reference links can be written as such.
    static func lines(kind: LeafKind, content: LeafContent, safe: Bool, references: ReferenceTable? = nil) -> [String] {
        switch (kind, content) {
        case (.paragraph, .inline(let inline)):
            return InlineSerializer(content: inline, context: .paragraph, safe: safe, references: references).markdown().components(separatedBy: "\n")
        case let (.heading(level, .atx(closed)), .inline(inline)):
            let text = InlineSerializer(content: inline, context: .heading, safe: safe, references: references).markdown()
            let hashes = String(repeating: "#", count: min(max(level, 1), 6))
            let closing = closed ? " " + hashes : ""
            return [text.isEmpty ? hashes + closing : hashes + " " + text + closing]
        case let (.heading(level, .setext), .inline(inline)):
            let markdown = InlineSerializer(content: inline, context: .paragraph, safe: safe, references: references).markdown()
            // A setext heading that writes nothing (empty, or only spaces and breaks) is just its underline, which reads
            // as text or a divider.
            guard !markdown.isEmpty else {
                return [String(repeating: "#", count: min(max(level, 1), 2))]
            }
            let lines = markdown.components(separatedBy: "\n")
            let width = max(3, min(lines.first?.count ?? 0, 80))
            return lines + [String(repeating: level == 1 ? "=" : "-", count: width)]
        case let (.code(.fenced(character, length, info)), .text(text)):
            let body = text.isEmpty ? [] : text.components(separatedBy: "\n")
            let fence = String(repeating: Character(UnicodeScalar(character)), count: fenceLength(character, length, body: body))
            // An info string starting with the fence's character would lengthen the opening fence past its closer.
            let separator = info.first == Character(UnicodeScalar(character)) ? " " : ""
            return [fence + separator + MarkdownEscaper.escapeInfo(info)] + body + [fence]
        case (.code(.indented), .text(let text)):
            return text.components(separatedBy: "\n").map { $0.isEmpty ? "" : "    " + $0 }
        case (.thematicBreak, _):
            return ["---"]
        case (.tableRow, .cells(let cells)):
            let written = cells.map { InlineSerializer(content: $0, context: .tableCell, safe: safe, references: references).markdown() }
            return [tableRow(written)]
        case let (.tableRow(row), _) where row.role == .delimiter:
            return [delimiterRow(row.table.alignments)]
        case (_, .text(let text)):
            return text.components(separatedBy: "\n")
        case (.empty, _), (_, .none):
            return [""]
        default:
            return [PlainTextProjection.text(of: content)]
        }
    }

    static func delimiterRow(_ alignments: [TableShape.Alignment]) -> String {
        let cells = alignments.map { alignment -> String in
            switch alignment {
            case .none:
                "---"
            case .left:
                ":--"
            case .center:
                ":-:"
            case .right:
                "--:"
            }
        }
        return tableRow(cells)
    }

    /// A table row of cells already written.
    static func tableRow(_ cells: [String]) -> String {
        "| " + cells.joined(separator: " | ") + " |"
    }

    /// A fence at least as long as the original and longer than any run of its character opening a body line, which
    /// would close it early.
    static func fenceLength(_ character: UInt8, _ length: Int, body: [String]) -> Int {
        let fenceCharacter = Character(UnicodeScalar(character))
        let longest = body.map { line in
            line.drop { $0 == " " }.prefix { $0 == fenceCharacter }.count
        }.max() ?? 0
        return max(length, 3, longest + 1)
    }
}
