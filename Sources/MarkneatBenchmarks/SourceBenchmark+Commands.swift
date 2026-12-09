import AppKit
import MarkneatEditor
import MarkneatKit

/// Format commands in source mode over the whole document, and asking whether each Format and Insert item can act.
extension SourceBenchmark {
    struct Commands: Codable {
        /// Every Format and Insert item asked once, as a menu or the toolbar asks, with a caret and after ⌘A: the slowest
        /// of `validationPasses`.
        var caretValidationMilliseconds: Double
        var selectAllValidationMilliseconds: Double
        var selectAllBoldMilliseconds: Double
        var undoBoldMilliseconds: Double
        var selectAllParagraphMilliseconds: Double
    }

    static let validationPasses = 5

    /// Runs after everything else: a command over the whole document keeps the text it replaced for Undo.
    static func commands(in textView: NSTextView, window: NSWindow) -> Commands {
        guard let actions = textView as? any MarkdownFormattingActions & NSUserInterfaceValidations else {
            fatalError("Source mode's text view takes no Format commands")
        }
        let items = formattingItems()
        let visible = textView.enclosingScrollView?.contentView.bounds ?? .zero
        let middle = textView.characterIndexForInsertion(at: NSPoint(x: 40, y: visible.midY))
        textView.setSelectedRange(NSRange(location: middle, length: 0))
        let caretValidation = validate(items, with: actions)
        textView.selectAll(nil)
        let selectAllValidation = validate(items, with: actions)
        let before = length(of: textView)
        let bold = timed {
            actions.formatInline(item(#selector(MarkdownFormattingActions.formatInline(_:)), EditorCommandTag.of(.bold)))
            window.displayIfNeeded()
        }
        // A command that beeped would pass for a fast one.
        guard length(of: textView) > before else {
            fatalError("selectAllBold: the command changed nothing")
        }
        let undo = timed {
            textView.undoManager?.undo()
            window.displayIfNeeded()
        }
        guard length(of: textView) == before else {
            fatalError("undoBold: the text isn't what it was")
        }
        textView.selectAll(nil)
        let paragraph = timed {
            actions.applyBlockStyle(item(#selector(MarkdownFormattingActions.applyBlockStyle(_:)), EditorCommandTag.of(.paragraph)))
            window.displayIfNeeded()
        }
        guard length(of: textView) != before else {
            fatalError("selectAllParagraph: the command changed nothing")
        }
        return Commands(
            caretValidationMilliseconds: caretValidation,
            selectAllValidationMilliseconds: selectAllValidation,
            selectAllBoldMilliseconds: Percentiles.round(bold),
            undoBoldMilliseconds: Percentiles.round(undo),
            selectAllParagraphMilliseconds: Percentiles.round(paragraph)
        )
    }

    /// The Format and Insert items source mode answers, each with its tag; Link is `editLink(_:)`'s, as in the menus.
    private static func formattingItems() -> [NSMenuItem] {
        let styles: [BlockStyle] = [.paragraph] + (1...6).map(BlockStyle.heading) + [.codeBlock, .bulletedList, .numberedList, .taskList, .quote]
        let plain: [Selector] = [
            #selector(MarkdownFormattingActions.indentListItem(_:)), #selector(MarkdownFormattingActions.outdentListItem(_:)),
            #selector(MarkdownFormattingActions.moveBlockUp(_:)), #selector(MarkdownFormattingActions.moveBlockDown(_:)),
            #selector(MarkdownFormattingActions.editLink(_:))
        ]
        return InlineFormat.allCases.map { item(#selector(MarkdownFormattingActions.formatInline(_:)), EditorCommandTag.of($0)) }
            + styles.map { item(#selector(MarkdownFormattingActions.applyBlockStyle(_:)), EditorCommandTag.of($0)) }
            + InsertCommand.allCases.filter { $0 != .link }.map {
                item(#selector(MarkdownFormattingActions.insertBlock(_:)), EditorCommandTag.of($0))
            }
            + plain.map { item($0, 0) }
    }

    private static func length(of textView: NSTextView) -> Int {
        textView.textStorage?.length ?? 0
    }

    private static func item(_ action: Selector, _ tag: Int) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        item.tag = tag
        return item
    }

    /// The slowest of `validationPasses` passes over `items`.
    private static func validate(_ items: [NSMenuItem], with validations: any NSUserInterfaceValidations) -> Double {
        let passes = (0..<validationPasses).map { _ in
            let start = DispatchTime.now()
            for item in items {
                _ = validations.validateUserInterfaceItem(item)
            }
            return ScrollBenchmark.milliseconds(since: start)
        }
        return Percentiles.round(passes.max() ?? 0)
    }
}
