import Foundation

/// What Insert ▸ and the slash menu add.
public enum InsertCommand: String, Sendable, CaseIterable {
    case link
    /// Image files chosen in a panel, which the editor brings in itself.
    case image
    /// A drawing on the app's canvas, which the editor brings in as an image.
    case sketch
    case table
    case divider
    case codeBlock
    case taskList
    case quote
    /// A field added to the front matter, which the editor's header writes once its row is left.
    case frontMatter
    /// A marker at the caret and its note, which the editor adds as two edits (`newFootnote(forMarkerIn:)`).
    case footnote
    /// A tag added to the front matter, which the editor's header writes once it's typed.
    case tags

    public var title: String {
        switch self {
        case .link:
            "Link…"
        case .image:
            "Image…"
        case .sketch:
            "Sketch…"
        case .table:
            "Table"
        case .divider:
            "Horizontal Divider"
        case .codeBlock:
            "Code Block"
        case .taskList:
            "Task List"
        case .quote:
            "Quote"
        case .frontMatter:
            "Property"
        case .footnote:
            "Footnote"
        case .tags:
            "Tags"
        }
    }

    public var symbolName: String {
        switch self {
        case .link:
            "link"
        case .image:
            "photo"
        case .sketch:
            "pencil.and.scribble"
        case .table:
            "tablecells"
        case .divider:
            "minus"
        case .codeBlock:
            "chevron.left.forwardslash.chevron.right"
        case .taskList:
            "checklist"
        case .quote:
            "text.quote"
        case .frontMatter:
            "doc.badge.gearshape"
        case .footnote:
            "textformat.superscript"
        case .tags:
            "tag"
        }
    }

    /// More words the slash menu finds the command by, besides its title.
    public var keywords: [String] {
        switch self {
        case .link:
            ["url", "hyperlink", "web", "card"]
        case .image:
            ["picture", "photo", "img", "figure", "screenshot"]
        case .sketch:
            ["drawing", "draw", "pencil", "scribble", "doodle", "handwriting"]
        case .table:
            ["grid", "rows", "columns", "spreadsheet"]
        case .divider:
            ["rule", "line", "hr", "separator"]
        case .codeBlock:
            ["code", "fence", "snippet", "pre"]
        case .taskList:
            ["todo", "checkbox", "check", "checklist"]
        case .quote:
            ["blockquote", "citation"]
        case .frontMatter:
            ["frontmatter", "yaml", "metadata", "properties", "field", "attribute"]
        case .footnote:
            ["note", "reference", "endnote"]
        case .tags:
            ["tag", "label", "category", "keywords"]
        }
    }
}

/// Inserting the blocks `InsertCommand` names, with the caret in a leaf.
extension MarkdownDocument {
    /// Whether `command` can be inserted with the caret in leaf `index`: a task list nowhere in a quote, and a link,
    /// image, sketch, footnote, field or tag never (the editor inserts its own: a card, chosen files, a drawing, a marker
    /// and its note, the front matter header's inputs).
    public func canInsert(_ command: InsertCommand, at index: Int) -> Bool {
        switch command {
        case .link, .image, .sketch, .footnote, .frontMatter, .tags:
            return false
        case .divider, .codeBlock, .quote, .table:
            return leaves.indices.contains(index)
        case .taskList:
            // cmark-gfm finds a task box only on a line that starts with its item's marker, never after a quote's `>`.
            guard leaves.indices.contains(index), !isQuoted(at: index) else {
                return false
            }
            // An empty task item is already what this would make.
            return !(isEmptyBlock(at: index) && itemOpened(at: index)?.task != nil)
        }
    }

    /// Inserts the block `command` makes for the caret in leaf `index`: an empty paragraph (or empty container's block)
    /// there becomes it; otherwise it goes right after that leaf (after the last row of a table), in its containers, in
    /// an empty paragraph already there or a new one.
    /// Returns where the caret goes (inside the new code block, item, or quote; in a new table's first header cell; on
    /// the empty paragraph after a divider), or nil when it doesn't apply.
    @discardableResult
    public mutating func insert(_ command: InsertCommand, at index: Int) -> DocumentPosition? {
        guard canInsert(command, at: index) else {
            return nil
        }
        let end = blockEnd(at: index)
        let target = isEmptyBlock(at: index) ? index : emptyParagraph(after: end) ?? insertParagraph(after: end)
        switch command {
        case .divider:
            changeKind(at: target, to: .thematicBreak)
            settleLists(around: target)
            return DocumentPosition(index: emptyParagraph(after: target) ?? insertParagraph(after: target), offset: 0)
        case .codeBlock:
            changeKind(at: target, to: .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: "")))
            settleLists(around: target)
        case .quote:
            wrapInQuote(target..<(target + 1))
        case .table:
            makeTable(at: target)
            settleLists(around: target)
        case .taskList:
            if itemOpened(at: target) != nil {
                setTask(false, ofItemAt: leaves[target].containers.depth - 1, around: target)
            } else {
                makeListItem(at: target, style: .taskList)
            }
        case .link, .image, .sketch, .frontMatter, .footnote, .tags:
            return nil
        }
        return DocumentPosition(index: target, offset: 0)
    }

    /// The label Insert ▸ Footnote gives a note, the number after the highest a note here has, and where the note goes
    /// for a marker in leaf `index`: after all the file holds and that leaf, before the empty paragraphs the editor
    /// keeps at the end. Those still inside a quote or item stay before it: after a note they'd open one of their own.
    public func newFootnote(forMarkerIn index: Int) -> (label: String, index: Int) {
        var place = max(unwrittenStart, index + 1)
        while place < leaves.count, leaves[place].containers.depth > 0 {
            place += 1
        }
        return (Self.footnoteLabel(after: references.footnotes), place)
    }

    /// A new note's label: the number after the highest a footnote's key (`ReferenceTable.footnoteKey(for:)`) names.
    static func footnoteLabel(after keys: some Sequence<String>) -> String {
        let highest = keys.compactMap { key -> Int? in
            let digits = key.dropFirst()
            return digits.utf8.allSatisfy { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") } ? Int(digits) : nil
        }.max() ?? 0
        return String(min(highest, Int.max - 1) + 1)
    }

    /// Adds an empty note labelled `label` at `index`, a block of its own outside every quote and list. Returns the
    /// caret in it, where its text goes. Typed into a paragraph instead, its `]:` would be saved escaped.
    @discardableResult
    public mutating func insertFootnoteDefinition(labelled label: String, at index: Int) -> DocumentPosition {
        let opening = "[^\(label)]: "
        insert([(kind: .raw(.footnoteDefinition), content: .text(opening))], at: index, containers: .root)
        return DocumentPosition(index: index, offset: opening.utf16.count)
    }

    /// Puts a marker for the note labelled `label` at `offset` of leaf `index`'s text (in a table row, in the cell
    /// there). It takes none of the styles around it, parting a run it lands in: code can hold no marker. Returns
    /// whether the leaf has text to take one, as an empty item or quote does once it's a paragraph.
    @discardableResult
    public mutating func insertFootnoteMarker(labelled label: String, at offset: Int, inLeaf index: Int) -> Bool {
        if leaves[index].kind == .empty {
            changeKind(at: index, to: .paragraph)
        }
        guard let inline = inlineText(at: index, covering: offset..<offset) else {
            return false
        }
        let content = inline.content
        let place = min(inline.local(offset..<offset).lowerBound, content.length)
        let marker = InlineContent(text: "\u{FFFC}", spans: [InlineSpan(0..<1, .footnoteReference(label: label))])
        replaceInlineText(inline, at: index, with: content.slice(0..<place).appending(marker).appending(content.slice(place..<content.length)))
        settleLists(around: index)
        return true
    }

    /// Whether the leaf at `index` is a block with nothing in it: an empty paragraph or an empty container's block.
    func isEmptyBlock(at index: Int) -> Bool {
        switch leaves[index].kind {
        case .empty:
            true
        case .paragraph:
            content(at: index).length == 0
        default:
            false
        }
    }

    /// The leaf a block inserted after the one at `index` follows: the last row of a table, which a block between its rows
    /// would cut in two, or the leaf itself.
    private func blockEnd(at index: Int) -> Int {
        guard let table = leaves[index].kind.tableID else {
            return index
        }
        var end = index
        while end + 1 < leaves.count, leaves[end + 1].kind.tableID == table {
            end += 1
        }
        return end
    }
}
