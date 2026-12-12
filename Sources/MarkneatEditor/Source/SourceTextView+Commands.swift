import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Format and Insert in source mode: each command is a `SourceCommands` edit of the Markdown, applied as one undo step.
extension SourceTextView: MarkdownFormattingActions {
    func indentListItem(_ sender: Any?) {
        run(named: "Indent") { SourceCommands.shiftItems(outward: false, in: $0, selection: $1, states: $2) }
    }

    func outdentListItem(_ sender: Any?) {
        run(named: "Outdent") { SourceCommands.shiftItems(outward: true, in: $0, selection: $1, states: $2) }
    }

    func moveBlockUp(_ sender: Any?) {
        run(named: "Move") { SourceCommands.moveLines(down: false, in: $0, selection: $1, states: $2) }
    }

    func moveBlockDown(_ sender: Any?) {
        run(named: "Move") { SourceCommands.moveLines(down: true, in: $0, selection: $1, states: $2) }
    }

    func formatInline(_ sender: Any?) {
        if let format = Self.commandTag(of: sender).flatMap(EditorCommandTag.format) {
            toggle(format)
        }
    }

    func applyBlockStyle(_ sender: Any?) {
        guard let style = Self.commandTag(of: sender).flatMap(EditorCommandTag.style) else {
            return
        }
        run(named: style.title) { SourceCommands.apply(style, in: $0, selection: $1, states: $2) }
    }

    func insertBlock(_ sender: Any?) {
        guard let command = Self.commandTag(of: sender).flatMap(EditorCommandTag.insert) else {
            return
        }
        switch command {
        case .image:
            chooseImagesToInsert()
        case .footnote:
            run(named: command.title) { text, selection, states in
                let label = SourceCommands.footnoteLabel(in: text, states: states)
                return SourceCommands.footnote(label: label, in: text, selection: selection, states: states)
            }
        default:
            run(named: command.title) { SourceCommands.insert(command, in: $0, selection: $1, states: $2) }
        }
    }

    func editLink(_ sender: Any?) {
        run(named: "Link") { SourceCommands.insert(.link, in: $0, selection: $1, states: $2) }
    }

    /// AppKit's own Underline (a Touch Bar's, a service's) is Markneat's: an underline span, not a font attribute.
    override func underline(_ sender: Any?) {
        toggle(.underline)
    }

    /// The Format and Insert items lead the context menu (`insertFormattingItems(_:into:for:)`).
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        insertFormattingItems(controller?.contextMenuItems?() ?? [], into: menu, for: event)
        return menu
    }

    private func toggle(_ format: InlineFormat) {
        run(named: format.style.undoName) { SourceCommands.toggle(format, in: $0, selection: $1, states: $2) }
    }

    /// The Format and Insert actions' tag, from a menu item or the app's own sender.
    private static func commandTag(of sender: Any?) -> Int? {
        (sender as? NSValidatedUserInterfaceItem)?.tag
    }

    /// Lands a composition, then applies what `transform` makes of the text, or beeps when it makes nothing.
    private func run(named name: String, _ transform: (NSString, NSRange, @escaping SourceLineStates) -> SourceEdit?) {
        commitComposition()
        guard isEditable, let (text, states) = lineStates(), let edit = transform(text, selectedRange(), states) else {
            NSSound.beep()
            return
        }
        apply(edit, named: name)
    }

    /// Applies `edit` as one undo step called `name`, kept apart from the typing before and after it, and selects what it
    /// says.
    func apply(_ edit: SourceEdit, named name: String) {
        guard let textStorage else {
            return
        }
        // A selection alone (a link's address): AppKit traps on no ranges to change, and Undo would take the name.
        guard !edit.changes.isEmpty else {
            select(edit.selection)
            return
        }
        let ranges = edit.changes.map { NSRange(location: $0.range.lowerBound, length: $0.range.count) }
        breakUndoCoalescing()
        guard shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: edit.changes.map(\.text)) else {
            NSSound.beep()
            return
        }
        textStorage.beginEditing()
        // From the end, so each range is still where the text before the edit had it.
        for (range, change) in zip(ranges, edit.changes).reversed() {
            textStorage.replaceCharacters(in: range, with: NSAttributedString(string: change.text, attributes: typingAttributes))
        }
        textStorage.endEditing()
        didChangeText()
        undoManager?.setActionName(name)
        select(edit.selection)
        breakUndoCoalescing()
    }

    /// Revealing a long selection lays all of it out, seconds over a large file: one the screen still overlaps after
    /// the edit stays put, and another shows its start.
    private func select(_ range: Range<Int>) {
        let selection = NSRange(location: range.lowerBound, length: range.count)
        setSelectedRange(selection)
        if selection.length <= Self.revealedLength {
            scrollRangeToVisible(selection)
        } else if NSIntersectionRange(shownCharacters() ?? NSRange(), selection).length == 0 {
            scrollRangeToVisible(NSRange(location: selection.location, length: 0))
        }
    }

    private static let revealedLength = 16_384

    /// Whether a Format or Insert item can act now; `nil` for items this doesn't decide. Reads the lines
    /// `can` bounds, and says yes past one too long: the command beeps if it can't act.
    func validateFormattingItem(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        let tag = item.tag
        switch item.action {
        case #selector(MarkdownFormattingActions.indentListItem(_:)), #selector(MarkdownFormattingActions.outdentListItem(_:)):
            let outward = item.action == #selector(MarkdownFormattingActions.outdentListItem(_:))
            return can { SourceCommands.canShiftItems(outward: outward, in: $0, selection: $1, states: $2) }
        case #selector(MarkdownFormattingActions.moveBlockUp(_:)), #selector(MarkdownFormattingActions.moveBlockDown(_:)):
            let down = item.action == #selector(MarkdownFormattingActions.moveBlockDown(_:))
            return can(readingPrevious: down ? 0 : 1) { SourceCommands.canMoveLines(down: down, in: $0, selection: $1, states: $2) }
        case #selector(MarkdownFormattingActions.formatInline(_:)):
            guard let format = EditorCommandTag.format(tag) else {
                return false
            }
            return can { SourceCommands.canToggle(format, in: $0, selection: $1, states: $2) }
        case #selector(MarkdownFormattingActions.applyBlockStyle(_:)):
            guard let style = EditorCommandTag.style(tag) else {
                return false
            }
            // Quote looks at the lines either side of the selection, for a table it would cut or take in; lists, below.
            let isList = style == .bulletedList || style == .numberedList || style == .taskList
            return can(readingPrevious: style == .quote ? 1 : 0, readingNext: style == .quote || isList ? 1 : 0) {
                SourceCommands.canApply(style, in: $0, selection: $1, states: $2)
            }
        case #selector(MarkdownFormattingActions.insertBlock(_:)):
            guard let command = EditorCommandTag.insert(tag), command != .image || canChooseImages else {
                return false
            }
            let readsHeader = command == .frontMatter || command == .tags
            // Images look either side of the selection, for a table they'd cut.
            let around = command == .image ? 1 : 0
            return can(readingPrevious: around, readingNext: around, readingHeader: readsHeader) {
                SourceCommands.canInsert(command, in: $0, selection: $1, states: $2)
            }
        case #selector(MarkdownFormattingActions.editLink(_:)):
            return can { SourceCommands.canInsert(.link, in: $0, selection: $1, states: $2) }
        default:
            return nil
        }
    }

    private func can(
        readingPrevious: Int = 0, readingNext: Int = 0, readingHeader: Bool = false,
        _ check: (NSString, NSRange, @escaping SourceLineStates) -> Bool
    ) -> Bool {
        guard isEditable, let (text, states) = lineStates() else {
            return false
        }
        let selection = selectedRange()
        // Front matter is read within its first 16 KB (`MarkdownDocument.headerLengthLimit`): a line starting there and
        // longer than `validatedLength` runs across its end.
        let lines = (previous: readingPrevious, next: readingNext)
        guard Self.linesAreShortEnoughToValidate(around: selection, reading: lines, in: text),
              !readingHeader || Self.lineStart(at: min(EditorLimits.validatedLength, text.length) - 1, in: text) != nil else {
            return true
        }
        return check(text, selection, states)
    }

    /// The text as it is now, and the states its lines start in, as the commands read them.
    func lineStates() -> (NSString, SourceLineStates)? {
        guard let highlighter, let textStorage else {
            return nil
        }
        let text = textStorage.string as NSString
        return (text, { highlighter.state(at: $0, in: text) })
    }

    /// Whether the lines the checks read stay within `EditorLimits.validatedLength`: the selection's first and last (and
    /// the one before a selection's end at a line start), the file's first, and `reading` lines above and below the
    /// selection. The checks copy a line to read it.
    private static func linesAreShortEnoughToValidate(
        around selection: NSRange, reading lines: (previous: Int, next: Int), in text: NSString
    ) -> Bool {
        let end = NSMaxRange(selection)
        guard let first = lineStart(at: selection.location, in: text), lineStart(at: end, in: text) != nil,
              selection.length == 0 || lineStart(at: end - 1, in: text) != nil, lineStart(at: 0, in: text) != nil else {
            return false
        }
        var start = first
        for _ in 0..<lines.previous where start > 0 {
            guard let previous = lineStart(at: start - 1, in: text) else {
                return false
            }
            start = previous
        }
        var next = end
        for _ in 0..<lines.next {
            // The line holding `next` is already known short, so its break is within the limit.
            let rest = NSRange(location: next, length: min(text.length - next, EditorLimits.validatedLength))
            let ending = text.rangeOfCharacter(from: lineBreaks, range: rest)
            guard ending.location != NSNotFound else {
                break
            }
            next = NSMaxRange(ending)
            if text.character(at: ending.location) == 0x0D, next < text.length, text.character(at: next) == 0x0A {
                next += 1
            }
            guard lineStart(at: next, in: text) != nil else {
                return false
            }
        }
        return true
    }

    /// Where the line holding `location` starts, found looking no further than `EditorLimits.validatedLength` either way
    /// for its ends; nil when it's longer.
    private static func lineStart(at location: Int, in text: NSString) -> Int? {
        let limit = EditorLimits.validatedLength
        var location = min(max(location, 0), text.length)
        // A CRLF's LF belongs to the line its CR ends.
        if location > 0, location < text.length, text.character(at: location) == 0x0A, text.character(at: location - 1) == 0x0D {
            location -= 1
        }
        let before = NSRange(location: max(location - limit, 0), length: min(location, limit))
        let after = NSRange(location: location, length: min(text.length - location, limit))
        let start = text.rangeOfCharacter(from: lineBreaks, options: .backwards, range: before)
        let ending = text.rangeOfCharacter(from: lineBreaks, range: after)
        guard let lineStart = start.location != NSNotFound ? NSMaxRange(start) : before.location == 0 ? 0 : nil,
              let contentEnd = ending.location != NSNotFound ? ending.location : NSMaxRange(after) == text.length ? text.length : nil,
              contentEnd - lineStart <= limit else {
            return nil
        }
        return lineStart
    }

    /// What `NSString` ends a line at, as the commands split lines: `CharacterSet.newlines` has form and line tabulation too.
    private static let lineBreaks = CharacterSet(charactersIn: "\n\r\u{85}\u{2028}\u{2029}")
}
