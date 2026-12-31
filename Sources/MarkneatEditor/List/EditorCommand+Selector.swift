import AppKit
import MarkneatEditorCore

/// AppKit's key commands as the rendered editor's.
extension EditorCommand {
    init(_ selector: Selector) {
        self = Self.commands[selector] ?? .other
    }

    /// The selector a key the list hands back to a block (`BlockTextHosting.performKey(_:)`) arrived as.
    var selector: Selector? {
        Self.selectors[self]
    }

    private static let commands: [Selector: EditorCommand] = [
        #selector(NSResponder.insertNewline(_:)): .newline,
        #selector(NSResponder.insertParagraphSeparator(_:)): .newline,
        #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): .newlineIgnoringFieldEditor,
        #selector(NSResponder.insertLineBreak(_:)): .lineBreak,
        #selector(NSResponder.insertTab(_:)): .tab,
        #selector(NSResponder.insertBacktab(_:)): .backtab,
        #selector(NSResponder.deleteBackward(_:)): .deleteBackward,
        #selector(NSResponder.deleteForward(_:)): .deleteForward,
        #selector(NSResponder.deleteWordBackward(_:)): .deleteOther,
        #selector(NSResponder.deleteWordForward(_:)): .deleteOther,
        #selector(NSResponder.deleteToBeginningOfLine(_:)): .deleteOther,
        #selector(NSResponder.deleteToEndOfLine(_:)): .deleteOther,
        #selector(NSResponder.deleteToBeginningOfParagraph(_:)): .deleteOther,
        #selector(NSResponder.deleteToEndOfParagraph(_:)): .deleteOther,
        #selector(NSResponder.deleteBackwardByDecomposingPreviousCharacter(_:)): .deleteOther,
        #selector(NSResponder.moveUp(_:)): .moveUp,
        #selector(NSResponder.moveDown(_:)): .moveDown,
        #selector(NSResponder.moveLeft(_:)): .moveLeft,
        #selector(NSResponder.moveRight(_:)): .moveRight,
        #selector(NSResponder.moveBackward(_:)): .moveBackward,
        #selector(NSResponder.moveForward(_:)): .moveForward,
        #selector(NSResponder.moveWordLeft(_:)): .moveWordLeft,
        #selector(NSResponder.moveWordRight(_:)): .moveWordRight,
        #selector(NSResponder.moveWordBackward(_:)): .moveWordLeft,
        #selector(NSResponder.moveWordForward(_:)): .moveWordRight,
        #selector(NSResponder.moveToBeginningOfLine(_:)): .moveToLineStart,
        #selector(NSResponder.moveToEndOfLine(_:)): .moveToLineEnd,
        #selector(NSResponder.moveToLeftEndOfLine(_:)): .moveToLineStart,
        #selector(NSResponder.moveToRightEndOfLine(_:)): .moveToLineEnd,
        #selector(NSResponder.moveToBeginningOfParagraph(_:)): .moveToParagraphStart,
        #selector(NSResponder.moveToEndOfParagraph(_:)): .moveToParagraphEnd,
        #selector(NSResponder.moveToBeginningOfDocument(_:)): .moveToDocumentStart,
        #selector(NSResponder.moveToEndOfDocument(_:)): .moveToDocumentEnd,
        #selector(NSResponder.pageUp(_:)): .pageUp,
        #selector(NSResponder.scrollPageUp(_:)): .pageUp,
        #selector(NSResponder.pageDown(_:)): .pageDown,
        #selector(NSResponder.scrollPageDown(_:)): .pageDown,
        #selector(NSResponder.cancelOperation(_:)): .cancel,
        #selector(NSResponder.moveRightAndModifySelection(_:)): .extend(.character(forward: true)),
        #selector(NSResponder.moveForwardAndModifySelection(_:)): .extend(.character(forward: true)),
        #selector(NSResponder.moveLeftAndModifySelection(_:)): .extend(.character(forward: false)),
        #selector(NSResponder.moveBackwardAndModifySelection(_:)): .extend(.character(forward: false)),
        #selector(NSResponder.moveWordRightAndModifySelection(_:)): .extend(.word(forward: true)),
        #selector(NSResponder.moveWordForwardAndModifySelection(_:)): .extend(.word(forward: true)),
        #selector(NSResponder.moveWordLeftAndModifySelection(_:)): .extend(.word(forward: false)),
        #selector(NSResponder.moveWordBackwardAndModifySelection(_:)): .extend(.word(forward: false)),
        #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)): .extend(.lineEdge(forward: true)),
        #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)): .extend(.lineEdge(forward: true)),
        #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)): .extend(.lineEdge(forward: false)),
        #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)): .extend(.lineEdge(forward: false)),
        #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)): .extend(.paragraphEdge(forward: true)),
        #selector(NSResponder.moveParagraphForwardAndModifySelection(_:)): .extend(.paragraph(forward: true)),
        #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)): .extend(.paragraphEdge(forward: false)),
        #selector(NSResponder.moveParagraphBackwardAndModifySelection(_:)): .extend(.paragraph(forward: false)),
        #selector(NSResponder.moveDownAndModifySelection(_:)): .extend(.line(forward: true)),
        #selector(NSResponder.moveUpAndModifySelection(_:)): .extend(.line(forward: false)),
        #selector(NSResponder.pageDownAndModifySelection(_:)): .extend(.page(forward: true)),
        #selector(NSResponder.pageUpAndModifySelection(_:)): .extend(.page(forward: false)),
        #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)): .extend(.document(forward: true)),
        #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)): .extend(.document(forward: false))
    ]

    /// Only the keys a selection across blocks hands back, Return, ⇧Return, and Tab, need their selector again.
    private static let selectors: [EditorCommand: Selector] = [
        .newline: #selector(NSResponder.insertNewline(_:)),
        .newlineIgnoringFieldEditor: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
        .lineBreak: #selector(NSResponder.insertLineBreak(_:)),
        .tab: #selector(NSResponder.insertTab(_:))
    ]
}
