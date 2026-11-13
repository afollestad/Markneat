import AppKit
import MarkneatKit
import SwiftUI

/// The slash menu: `/` typed in an empty paragraph offers the blocks it can become, narrowed by what's typed after it.
/// ↑ and ↓ move the choice and Return takes it, the keyboard staying in the paragraph; Esc, or any other way out of
/// the `/` and its word, closes it. Choosing takes the `/` and its word away and makes the block, one undo step.
extension BlockListView {
    struct SlashMenuSession {
        let host: NSView
        let model: SlashMenuModel
        let leaf: Int
        let block: BlockID
        var items: [SlashItem]
    }

    /// A `/` typed (not pasted) as an empty paragraph's whole text opens the menu.
    func typedSlash(in view: TextBlockView) {
        guard isEditable, !isPastingText, selection == nil, let document, let item = item(of: view) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        guard document.leaves[leafIndex].kind == .paragraph, case .inline(let content) = document.content(at: leafIndex),
              content.text == "/", content.spans.isEmpty else {
            return
        }
        closeSlashMenu()
        let model = SlashMenuModel()
        let host = NSHostingView(rootView: SlashMenu(model: model, accent: Color(nsColor: theme.accent)))
        addSubview(host)
        slashMenu = SlashMenuSession(host: host, model: model, leaf: leafIndex, block: document.leaves[leafIndex].id, items: [])
        model.onChoose = { [weak self] row in self?.chooseSlashItem(row) }
        refreshSlashMenu(query: "")
    }

    /// The paragraph the menu was opened in changed: the menu narrows to what's typed after the `/`, or closes once the
    /// text no longer starts with it, holds a space, or matches nothing.
    func slashMenuTextDidChange(in view: TextBlockView) {
        guard let menu = slashMenu, let document, let item = item(of: view), index.leaf(ofItem: item) == menu.leaf,
              case .inline(let content) = document.content(at: menu.leaf) else {
            return
        }
        let text = content.text
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace), content.spans.isEmpty else {
            closeSlashMenu()
            return
        }
        refreshSlashMenu(query: String(text.dropFirst()))
    }

    /// A key while the menu shows: ↑ and ↓ move the choice, Return and Tab take it, Esc closes the menu. Returns whether
    /// the key was the menu's; any other key but Backspace (which narrows it again) closes it and goes on.
    func performSlashMenuKey(_ selector: Selector) -> Bool {
        guard let menu = slashMenu else {
            return false
        }
        switch selector {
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
        guard let document, menu.leaf < document.leaves.count, document.leaves[menu.leaf].id == menu.block,
              let view = mounted[index.firstItem(ofLeaf: menu.leaf)]?.view else {
            closeSlashMenu()
            return
        }
        let anchor = convert(caretRect(in: view, at: 0), from: canvas)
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
        guard var menu = slashMenu, let document else {
            return
        }
        let items = SlashItem.all.filter { item in
            guard item.matches(query) else {
                return false
            }
            switch item {
            case .style(let style):
                return document.canApply(style, to: menu.leaf..<(menu.leaf + 1))
            case .insert(let command):
                return command == .link || (command == .image ? canInsertImages : document.canInsert(command, at: menu.leaf))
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
    /// link's card opens once they've gone).
    private func chooseSlashItem(_ row: Int) {
        guard let menu = slashMenu, menu.items.indices.contains(row) else {
            return
        }
        closeSlashMenu()
        let item = menu.items[row]
        // Still the `/` and its word: a Replace from the find bar can change the paragraph under the menu.
        guard let document, menu.leaf < document.leaves.count, document.leaves[menu.leaf].id == menu.block,
              case .inline(let content) = document.content(at: menu.leaf), content.text.hasPrefix("/"),
              !content.text.contains(where: \.isWhitespace) else {
            return
        }
        let leafIndex = menu.leaf
        var caret: DocumentPosition? = DocumentPosition(index: leafIndex, offset: 0)
        let committed = commitStructural(touching: leafIndex, named: item.title, diffing: true) { document in
            document.replaceContent(at: leafIndex, with: .inline(.empty))
            switch item {
            case .style(let style):
                caret = document.apply(style, to: leafIndex..<(leafIndex + 1)).map { DocumentPosition(index: $0.lowerBound, offset: 0) } ?? caret
            case .insert(let command) where command != .link && command != .image:
                caret = document.insert(command, at: leafIndex)
            case .insert:
                break
            }
        }
        guard committed, let caret else {
            return
        }
        placeCaret(at: caret)
        if case .insert(.link) = item {
            editLink()
        } else if case .insert(.image) = item {
            chooseImagesToInsert()
        }
    }
}

/// What the slash menu offers: the blocks an empty paragraph can become, and those it can make in its place.
enum SlashItem: Equatable {
    case style(BlockStyle)
    case insert(InsertCommand)

    static let all: [SlashItem] = [
        .style(.heading(1)), .style(.heading(2)), .style(.heading(3)), .style(.bulletedList), .style(.numberedList), .style(.taskList),
        .style(.quote), .style(.codeBlock), .insert(.table), .insert(.divider), .insert(.link), .insert(.image), .insert(.frontMatter)
    ]

    var title: String {
        switch self {
        case .style(let style):
            BlockListView.title(of: style)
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
