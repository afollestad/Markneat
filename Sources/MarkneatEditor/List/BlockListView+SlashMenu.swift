import AppKit
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// The slash menu: `/` typed in an empty paragraph offers the blocks it can become, narrowed by what's typed after it,
/// and in an empty table cell, what can go in one (a link, an image). ↑ and ↓ move the choice and Return takes it, the
/// keyboard staying in the text; Esc, or any other way out of the `/` and its word, closes it. Choosing takes the `/`
/// and its word away and makes the block, one undo step.
extension BlockListView {
    struct SlashMenuSession {
        let host: NSView
        let model: SlashMenuModel
        let leaf: Int
        let block: BlockID
        /// The table cell it was opened in.
        let column: Int?
        var items: [SlashItem]
    }

    /// A `/` typed (not pasted) as an empty paragraph's, or table cell's, whole text opens the menu.
    func typedSlash(in view: TextBlockView) {
        guard isEditable, !engine.isPastingText, engine.selection == nil, let document = engine.document, let item = engine.item(of: view) else {
            return
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        let kind = document.leaves[leafIndex].kind
        let caret = BlockListEngine.modelOffset(view.selectedRange().location, in: view)
        guard kind == .paragraph || BlockListEngine.holdsCells(kind), let text = document.inlineText(at: leafIndex, covering: caret..<caret),
              text.content.text == "/", text.content.spans.isEmpty else {
            return
        }
        closeSlashMenu()
        let model = SlashMenuModel()
        let host = NSHostingView(rootView: SlashMenu(model: model, accent: Color(nsColor: theme.accent)))
        addSubview(host)
        slashMenu = SlashMenuSession(host: host, model: model, leaf: leafIndex, block: document.leaves[leafIndex].id, column: text.column, items: [])
        model.onChoose = { [weak self] row in self?.chooseSlashItem(row) }
        refreshSlashMenu(query: "")
    }

    /// The paragraph the menu was opened in changed: the menu narrows to what's typed after the `/`, or closes once the
    /// text no longer starts with it, holds a space, or matches nothing.
    func slashMenuTextDidChange(in view: TextBlockView) {
        guard let menu = slashMenu, let document = engine.document, let item = engine.item(of: view), engine.index.leaf(ofItem: item) == menu.leaf,
              let content = document.inlineText(at: menu.leaf, column: menu.column)?.content else {
            return
        }
        let text = content.text
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace), content.spans.isEmpty else {
            closeSlashMenu()
            return
        }
        refreshSlashMenu(query: String(text.dropFirst()))
    }

    /// A key while the menu shows: ↑ and ↓ move the choice, Return and Tab take it (in a table cell, Tab is the table's
    /// and closes it), Esc closes the menu. Returns whether the key was the menu's; any other key but Backspace (which
    /// narrows it again) closes it and goes on.
    func performSlashMenuKey(_ selector: Selector) -> Bool {
        guard let menu = slashMenu else {
            return false
        }
        switch selector {
        case #selector(NSResponder.insertTab(_:)) where menu.column != nil:
            // In a cell, Tab is the table's: on to the next cell, the `/` staying as typed.
            closeSlashMenu()
            return false
        case #selector(NSResponder.moveUp(_:)):
            menu.model.move(by: -1)
        case #selector(NSResponder.moveDown(_:)):
            menu.model.move(by: 1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)),
             #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertParagraphSeparator(_:)):
            chooseSlashItem(menu.model.selected)
        case #selector(NSResponder.cancelOperation(_:)):
            closeSlashMenu()
        case #selector(NSResponder.deleteBackward(_:)):
            return false
        default:
            closeSlashMenu()
            return false
        }
        return true
    }

    /// A menu opened in a table cell goes once the caret leaves the cell, which a click in the same row does without the
    /// keyboard leaving its view (the menu takes the arrows itself); an input method selecting a clause of what it
    /// composes there keeps it.
    func slashMenuFollowSelection() {
        guard let menu = slashMenu, let column = menu.column else {
            return
        }
        let view = window?.firstResponder as? TextBlockView
        let caret = view?.selectedRange()
        if let view, let caret, caret.length == 0 || view.hasMarkedText(), engine.item(of: view).map({ engine.index.leaf(ofItem: $0) }) == menu.leaf,
           view.cell(at: caret.location)?.column == column {
            return
        }
        closeSlashMenu()
    }

    func closeSlashMenu() {
        guard let menu = slashMenu else {
            return
        }
        slashMenu = nil
        menu.host.removeFromSuperview()
    }

    /// Keeps the menu under the paragraph's start as the blocks move, or closes it once the paragraph is gone.
    func positionSlashMenu() {
        guard let menu = slashMenu else {
            return
        }
        guard let document = engine.document, menu.leaf < document.leaves.count, document.leaves[menu.leaf].id == menu.block,
              let view = engine.mounted[engine.index.firstItem(ofLeaf: menu.leaf)]?.view.textBlock else {
            closeSlashMenu()
            return
        }
        let start = menu.column.flatMap { view.cellRanges.indices.contains($0) ? view.cellRanges[$0].location : nil } ?? 0
        let anchor = convert(caretRect(in: view, at: start), from: canvas)
        let size = SlashMenu.size(rows: menu.model.rows.count)
        let gap: CGFloat = 4
        var origin = NSPoint(x: anchor.minX, y: isFlipped ? anchor.maxY + gap : anchor.minY - gap - size.height)
        let fitsBelow = isFlipped ? origin.y + size.height <= bounds.maxY : origin.y >= bounds.minY
        if !fitsBelow {
            origin.y = isFlipped ? anchor.minY - gap - size.height : anchor.maxY + gap
        }
        origin.x = min(max(origin.x, bounds.minX + 8), bounds.maxX - size.width - 8)
        menu.host.frame = NSRect(origin: origin, size: size)
    }

    private func refreshSlashMenu(query: String) {
        guard var menu = slashMenu, let document = engine.document else {
            return
        }
        let items = SlashItem.all.filter { item in
            guard item.matches(query) else {
                return false
            }
            // A cell holds a line of text, which takes a link or an image.
            if menu.column != nil {
                return item == .insert(.link) || (item == .insert(.image) && canInsertImages)
            }
            switch item {
            case .style(let style):
                return document.canApply(style, to: menu.leaf..<(menu.leaf + 1))
            case .insert(.link):
                return true
            case .insert(.image):
                return canInsertImages
            case .insert(let command) where command == .frontMatter || command == .tags:
                return canBeginFrontMatter(command)
            case .insert(let command):
                return document.canInsert(command, at: menu.leaf)
            }
        }
        guard !items.isEmpty else {
            closeSlashMenu()
            return
        }
        menu.items = items
        slashMenu = menu
        menu.model.rows = items.enumerated().map { SlashMenuModel.Row(id: $0.offset, title: $0.element.title, symbol: $0.element.symbol) }
        menu.model.selected = 0
        positionSlashMenu()
    }

    /// Takes the menu's `row`: the `/` and its word go, and the paragraph becomes the block chosen, as one undo step (a
    /// link's card, or the front matter header's input, opens once they've gone).
    private func chooseSlashItem(_ row: Int) {
        guard let menu = slashMenu, menu.items.indices.contains(row) else {
            return
        }
        closeSlashMenu()
        let item = menu.items[row]
        // Still the `/` and its word: a Replace from the find bar can change the paragraph under the menu.
        guard let document = engine.document, menu.leaf < document.leaves.count, document.leaves[menu.leaf].id == menu.block,
              let text = document.inlineText(at: menu.leaf, column: menu.column), text.content.text.hasPrefix("/"),
              !text.content.text.contains(where: \.isWhitespace) else {
            return
        }
        let leafIndex = menu.leaf
        var caret: DocumentPosition? = DocumentPosition(index: leafIndex, offset: text.start)
        let committed = engine.commitStructural(touching: leafIndex, named: item.title, diffing: true) { document in
            document.replaceInlineText(text, at: leafIndex, with: .empty)
            // Where the cell starts in the document committed to: a save since the `/` can have trimmed a cell before it.
            caret = DocumentPosition(index: leafIndex, offset: document.inlineText(at: leafIndex, column: menu.column)?.start ?? text.start)
            switch item {
            case .style(let style):
                caret = document.apply(style, to: leafIndex..<(leafIndex + 1)).map { DocumentPosition(index: $0.lowerBound, offset: 0) } ?? caret
            case .insert(.link), .insert(.image), .insert(.frontMatter), .insert(.tags):
                break
            case .insert(let command):
                caret = document.insert(command, at: leafIndex)
            }
        }
        guard committed, let caret else {
            return
        }
        engine.placeCaret(at: caret)
        switch item {
        case .insert(.link):
            editLink()
        case .insert(.image):
            chooseImagesToInsert()
        case .insert(let command) where command == .frontMatter || command == .tags:
            beginFrontMatter(command)
        default:
            break
        }
    }
}

/// What the slash menu offers: the blocks an empty paragraph can become, and those it can make in its place.
enum SlashItem: Equatable {
    case style(BlockStyle)
    case insert(InsertCommand)

    static let all: [SlashItem] = [
        .style(.heading(1)), .style(.heading(2)), .style(.heading(3)), .style(.bulletedList), .style(.numberedList), .style(.taskList),
        .style(.quote), .style(.codeBlock), .insert(.table), .insert(.divider), .insert(.link), .insert(.image), .insert(.frontMatter),
        .insert(.tags)
    ]

    var title: String {
        switch self {
        case .style(let style):
            style.title
        case .insert(.link):
            "Link"
        case .insert(.image):
            "Image"
        case .insert(let command):
            command.title
        }
    }

    var symbol: String {
        switch self {
        case .style(.heading(let level)):
            ["textformat.size.larger", "textformat.size", "textformat.size.smaller"][min(max(level, 1), 3) - 1]
        case .style(.bulletedList):
            "list.bullet"
        case .style(.numberedList):
            "list.number"
        case .style(.taskList):
            "checklist"
        case .style(.quote):
            "text.quote"
        case .style(.codeBlock):
            "chevron.left.forwardslash.chevron.right"
        case .style:
            "paragraphsign"
        case .insert(let command):
            command.symbolName
        }
    }

    var insertCommand: InsertCommand? {
        if case .insert(let command) = self {
            return command
        }
        return nil
    }

    /// Whether `query`, what's typed after the `/`, names this item: the start of a word of its title or of a keyword.
    func matches(_ query: String) -> Bool {
        let query = query.lowercased()
        guard !query.isEmpty else {
            return true
        }
        let words = title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) + keywords
        return title.lowercased().hasPrefix(query) || words.contains { $0.hasPrefix(query) }
    }

    private var keywords: [String] {
        switch self {
        case .style(.heading(let level)):
            ["h\(level)", "title"]
        case .style(.bulletedList):
            ["bullet", "unordered", "ul"]
        case .style(.numberedList):
            ["ordered", "ol"]
        case .style(.taskList):
            ["todo", "checkbox", "check"]
        case .style(.quote):
            ["blockquote"]
        case .style(.codeBlock):
            ["pre", "snippet", "fence"]
        case .style:
            []
        case .insert(let command):
            command.keywords
        }
    }
}
