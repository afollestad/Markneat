import MarkneatEditorCore
import MarkneatKit

extension MenuCommand {
    package static let inlineCommands: [MenuCommand] = [.bold, .italic, .underline, .strikethrough, .inlineCode, .link]
    package static let blockStyleCommands: [MenuCommand] = [.paragraph, .heading1, .heading2, .heading3, .heading4, .heading5, .heading6, .codeBlock]
    package static let listCommands: [MenuCommand] = [.bulletedList, .numberedList, .taskList, .quote]
    package static let nestingCommands: [MenuCommand] = [.indent, .outdent]
    package static let insertCommands: [MenuCommand] = [
        .link, .insertImage, .insertTable, .insertDivider, .insertCodeBlock, .insertTaskList, .insertQuote, .insertFrontMatter,
        .insertTags, .insertFootnote
    ]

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
