import AppKit

/// What moved the selection, as VoiceOver hears it from a text view with each change: AppKit's and WebKit's text views
/// send it under keys AppKit doesn't publish (`AXTextStateChangeType` and its kin, which Chromium sends too). Without it
/// VoiceOver guesses, and reads the word before the caret where an arrow moved it a line.
struct AccessibilityTextChange: Equatable {
    enum Kind: Int {
        case edit = 1
        case move = 2
        case extend = 3
    }

    enum Direction: Int {
        case unknown = 0
        case beginning
        case end
        case previous
        case next
        case discontiguous
    }

    enum Granularity: Int {
        case unknown = 0
        case character
        case word
        case line
        case sentence
        case paragraph
        case page
        case document
        case all
    }

    var kind: Kind
    var direction = Direction.unknown
    var granularity = Granularity.unknown

    /// The selection put somewhere new, not moved along the text: a click, a heading the rotor found, a match.
    static let jump = Self(kind: .move, direction: .discontiguous)
    /// The text changed under the selection (typing, a delete), which the value's own notice tells of.
    static let edit = Self(kind: .edit)

    var userInfo: [NSAccessibility.NotificationUserInfoKey: Any] {
        [
            Self.typeKey: kind.rawValue,
            Self.directionKey: direction.rawValue,
            Self.granularityKey: granularity.rawValue
        ]
    }

    private static let typeKey = NSAccessibility.NotificationUserInfoKey(rawValue: "AXTextStateChangeType")
    private static let directionKey = NSAccessibility.NotificationUserInfoKey(rawValue: "AXTextSelectionDirection")
    private static let granularityKey = NSAccessibility.NotificationUserInfoKey(rawValue: "AXTextSelectionGranularity")

    /// Moves by name, without "AndModifySelection", which extends instead.
    private static let moves: [String: (Direction, Granularity)] = [
        "moveLeft:": (.previous, .character),
        "moveBackward:": (.previous, .character),
        "moveRight:": (.next, .character),
        "moveForward:": (.next, .character),
        "moveUp:": (.previous, .line),
        "moveDown:": (.next, .line),
        "moveWordLeft:": (.previous, .word),
        "moveWordBackward:": (.previous, .word),
        "moveWordRight:": (.next, .word),
        "moveWordForward:": (.next, .word),
        "moveToBeginningOfLine:": (.beginning, .line),
        "moveToLeftEndOfLine:": (.beginning, .line),
        "moveToEndOfLine:": (.end, .line),
        "moveToRightEndOfLine:": (.end, .line),
        "moveToBeginningOfParagraph:": (.beginning, .paragraph),
        "moveToEndOfParagraph:": (.end, .paragraph),
        "moveParagraphBackward:": (.previous, .paragraph),
        "moveParagraphForward:": (.next, .paragraph),
        "moveToBeginningOfDocument:": (.beginning, .document),
        "moveToEndOfDocument:": (.end, .document),
        "pageUp:": (.previous, .page),
        "pageDown:": (.next, .page)
    ]

    private static let edits: Set<String> = [
        "insertNewline:", "insertLineBreak:", "insertParagraphSeparator:", "insertNewlineIgnoringFieldEditor:",
        "insertTab:", "insertBacktab:", "insertTabIgnoringFieldEditor:",
        "deleteBackward:", "deleteForward:", "deleteWordBackward:", "deleteWordForward:",
        "deleteToBeginningOfLine:", "deleteToEndOfLine:", "deleteToBeginningOfParagraph:", "deleteToEndOfParagraph:",
        "deleteBackwardByDecomposingPreviousCharacter:", "yank:", "transpose:", "transposeWords:",
        "capitalizeWord:", "uppercaseWord:", "lowercaseWord:"
    ]
}

extension AccessibilityTextChange {
    /// What the key command `selector` does to the selection, or `nil` for one that isn't a move or an edit.
    init?(command selector: Selector) {
        let name = NSStringFromSelector(selector)
        if Self.edits.contains(name) {
            self = .edit
            return
        }
        if name == "selectAll:" {
            self.init(kind: .extend, granularity: .all)
            return
        }
        let extends = name.hasSuffix("AndModifySelection:")
        let base = extends ? String(name.dropLast("AndModifySelection:".count)) + ":" : name
        guard let (direction, granularity) = Self.moves[base] else {
            return nil
        }
        self.init(kind: extends ? .extend : .move, direction: direction, granularity: granularity)
    }
}
