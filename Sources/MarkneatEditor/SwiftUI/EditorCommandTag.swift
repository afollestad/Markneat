import MarkneatKit

/// The tags the rendered view's Format and Insert actions (`MarkdownEditorActions`) read from their sender: which
/// style or block each item stands for. The app builds its menus, toolbar, and context menus with them.
public enum EditorCommandTag {
    public static func of(_ format: InlineFormat) -> Int {
        format.rawValue
    }

    public static func of(_ style: BlockStyle) -> Int {
        switch style {
        case .paragraph: 0
        case .heading(let level): min(max(level, 1), 6)
        case .codeBlock: 7
        case .bulletedList: 8
        case .numberedList: 9
        case .taskList: 10
        case .quote: 11
        }
    }

    public static func of(_ command: InsertCommand) -> Int {
        InsertCommand.allCases.firstIndex(of: command) ?? 0
    }

    public static func of(_ command: TableCommand) -> Int {
        command.rawValue
    }

    static func format(_ tag: Int) -> InlineFormat? {
        InlineFormat(rawValue: tag)
    }

    static func style(_ tag: Int) -> BlockStyle? {
        switch tag {
        case 0: .paragraph
        case 1...6: .heading(tag)
        case 7: .codeBlock
        case 8: .bulletedList
        case 9: .numberedList
        case 10: .taskList
        case 11: .quote
        default: nil
        }
    }

    static func insert(_ tag: Int) -> InsertCommand? {
        InsertCommand.allCases.indices.contains(tag) ? InsertCommand.allCases[tag] : nil
    }

    static func table(_ tag: Int) -> TableCommand? {
        TableCommand(rawValue: tag)
    }
}
