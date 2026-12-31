import MarkneatEditorCore
import MarkneatKit

extension MenuCommand {
    package static let inlineCommands: [MenuCommand] = [.bold, .italic, .underline, .strikethrough, .inlineCode, .link]
    package static let blockStyleCommands: [MenuCommand] = [.paragraph, .heading1, .heading2, .heading3, .heading4, .heading5, .heading6, .codeBlock]
    package static let listCommands: [MenuCommand] = [.bulletedList, .numberedList, .taskList, .quote]
    package static let nestingCommands: [MenuCommand] = [.indent, .outdent]
    /// The Style toolbar menu's symbol, which every Block Style submenu shows too.
    package static let blockStyleSymbol = "textformat"
    /// The Insert toolbar menu's symbol, which every Insert submenu shows too.
    package static let insertSymbol = "text.badge.plus"
    package static let insertCommands: [MenuCommand] = [
        .link, .insertImage, .insertSketch, .insertTable, .insertDivider, .insertCodeBlock, .insertTaskList, .insertQuote, .insertFrontMatter,
        .insertTags, .insertFootnote
    ]

    /// Its title in the menus. UIKit tells the menu bar's items with no shortcut apart by title alone and turns away a menu
    /// that repeats one, so Insert's Task List differs from Format's by a space.
    package var itemTitle: String {
        self == .insertTaskList ? title + " " : title
    }

    /// The SF Symbol every menu shows beside a Format or Insert command; nil for the others.
    package var symbol: String? {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        case .inlineCode: "curlybraces"
        case .paragraph: "paragraphsign"
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6: "\(headingLevel ?? 1).square"
        case .codeBlock: InsertCommand.codeBlock.symbolName
        case .bulletedList: "list.bullet"
        case .numberedList: "list.number"
        case .taskList: InsertCommand.taskList.symbolName
        case .quote: InsertCommand.quote.symbolName
        case .indent: "increase.indent"
        case .outdent: "decrease.indent"
        case .moveBlockUp: "arrow.up"
        case .moveBlockDown: "arrow.down"
        case .exitCodeBlock: "return"
        default:
            if case .insert(let command) = formatCommand {
                command.symbolName
            } else {
                nil
            }
        }
    }

    /// The Format or Insert command source mode takes for this one, or nil when it isn't one.
    package var formatCommand: FormatCommand? {
        switch self {
        case .bold: .toggle(.bold)
        case .italic: .toggle(.italic)
        case .underline: .toggle(.underline)
        case .strikethrough: .toggle(.strikethrough)
        case .inlineCode: .toggle(.code)
        case .paragraph: .style(.paragraph)
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6: .style(.heading(headingLevel ?? 1))
        case .codeBlock: .style(.codeBlock)
        case .bulletedList: .style(.bulletedList)
        case .numberedList: .style(.numberedList)
        case .taskList: .style(.taskList)
        case .quote: .style(.quote)
        case .link: .insert(.link)
        case .insertImage: .insert(.image)
        case .insertSketch: .insert(.sketch)
        case .insertTable: .insert(.table)
        case .insertDivider: .insert(.divider)
        case .insertCodeBlock: .insert(.codeBlock)
        case .insertTaskList: .insert(.taskList)
        case .insertQuote: .insert(.quote)
        case .insertFrontMatter: .insert(.frontMatter)
        case .insertTags: .insert(.tags)
        case .insertFootnote: .insert(.footnote)
        case .indent: .indent
        case .outdent: .outdent
        case .moveBlockUp: .moveUp
        case .moveBlockDown: .moveDown
        default: nil
        }
    }
}
