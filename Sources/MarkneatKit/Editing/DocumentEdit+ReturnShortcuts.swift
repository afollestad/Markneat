import Foundation

/// A block's Markdown typed as a whole paragraph, which turns the paragraph into that block as Return is pressed at its
/// end: a code fence (three or more backticks or tildes, then an info string) opens an empty code block, and a thematic
/// break (three or more `-`, `*`, or `_`) becomes a divider with an empty paragraph after it, and a table row (text
/// between pipes, `| a | b |`) becomes a table's header, with an empty row under it.
public enum ReturnShortcut: Equatable, Sendable {
    case codeFence(character: UInt8, length: Int, info: String)
    case divider
    /// The header's cells, as typed.
    case table([String])

    /// The shortcut `text`, a paragraph's whole text, spells.
    public static func matching(_ text: String) -> ReturnShortcut? {
        guard !text.contains(where: \.isNewline) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let bytes = Array(trimmed.utf8)
        guard let first = bytes.first else {
            return nil
        }
        if first == UInt8(ascii: "`") || first == UInt8(ascii: "~") {
            let length = bytes.prefix { $0 == first }.count
            // The fence's characters are ASCII: one byte, one character each.
            let info = trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces)
            // A backtick fence's info string holds no backtick: CommonMark reads such a line as inline code.
            guard length >= 3, first != UInt8(ascii: "`") || !info.contains("`") else {
                return nil
            }
            return .codeFence(character: first, length: length, info: info)
        }
        if first == UInt8(ascii: "|") {
            return tableRow(bytes)
        }
        let rules: Set<UInt8> = [UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "_")]
        guard rules.contains(first), bytes.allSatisfy({ $0 == first || $0 == 32 || $0 == 9 }), bytes.count(where: { $0 == first }) >= 3 else {
            return nil
        }
        return .divider
    }

    /// A line opening and closing with an unescaped pipe, with something between, as the cells cmark-gfm would read in
    /// it (`GFMTableSplitter`), each `\|` a pipe.
    private static func tableRow(_ bytes: [UInt8]) -> ReturnShortcut? {
        guard bytes.count >= 3, bytes.last == UInt8(ascii: "|"), bytes[bytes.count - 2] != UInt8(ascii: "\\") else {
            return nil
        }
        let cells = GFMTableSplitter.cells(in: bytes).map { range in
            String(utf8: bytes[range]).replacingOccurrences(of: "\\|", with: "|")
        }
        guard !cells.allSatisfy(\.isEmpty) else {
            return nil
        }
        return .table(cells)
    }
}

extension MarkdownDocument {
    /// Whether the leaf at `index` turns into the block `shortcut` names: a paragraph whose text, unstyled, spells it.
    /// Text written with escapes (`\---`) was kept a paragraph on purpose.
    public func canApply(_ shortcut: ReturnShortcut, at index: Int) -> Bool {
        guard leaves[index].kind == .paragraph, case .inline(let content) = content(at: index), content.spans.isEmpty,
              content.origins.isEmpty else {
            return false
        }
        return ReturnShortcut.matching(content.text) == shortcut
    }

    /// Turns the leaf at `index` into the block `shortcut` names, in the containers it's in. Returns the leaf the caret
    /// goes to: the new code block, the empty paragraph made after the divider, or a new table's first body row; `nil`
    /// when it doesn't apply.
    @discardableResult
    public mutating func apply(_ shortcut: ReturnShortcut, at index: Int) -> Int? {
        guard canApply(shortcut, at: index) else {
            return nil
        }
        switch shortcut {
        case let .codeFence(character, length, info):
            changeKind(at: index, to: .code(.fenced(character: character, length: length, info: info)))
            replaceContent(at: index, with: .text(""))
            return index
        case .divider:
            changeKind(at: index, to: .thematicBreak)
            return emptyParagraph(after: index) ?? insertParagraph(after: index)
        case .table(let cells):
            makeTable(at: index, header: cells.map { InlineContent(text: $0) }, bodyRows: 1)
            // The caret starts the row under the header (past its delimiter).
            return index + 2
        }
    }

    /// The empty paragraph right after the leaf at `index`, in the same containers, where the caret leaving a code block
    /// goes (⌘Return), or `nil` when there's none to go to (`insertParagraph(after:)` makes one).
    public func emptyParagraph(after index: Int) -> Int? {
        let next = index + 1
        guard next < leaves.count, leaves[next].kind == .paragraph, leaves[next].containers == leaves[index].containers,
              content(at: next).length == 0 else {
            return nil
        }
        return next
    }

    /// Makes an empty paragraph right after the leaf at `index`, in the same containers. Returns its index.
    @discardableResult
    public mutating func insertParagraph(after index: Int) -> Int {
        insert([(kind: .paragraph, content: .inline(.empty))], at: index + 1, containers: leaves[index].containers).lowerBound
    }
}
