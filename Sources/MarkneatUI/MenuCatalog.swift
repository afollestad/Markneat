import SwiftUI

/// A key equivalent: the key and its modifiers.
package struct MenuShortcut: Hashable {
    package let key: Character
    package let modifiers: EventModifiers

    init(_ key: Character, _ modifiers: EventModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    var keyEquivalent: KeyEquivalent {
        KeyEquivalent(key)
    }

    package static func == (lhs: MenuShortcut, rhs: MenuShortcut) -> Bool {
        lhs.key == rhs.key && lhs.modifiers.rawValue == rhs.modifiers.rawValue
    }

    package func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers.rawValue)
    }
}

/// The menu bar menu a command lives in.
enum MenuHome: Hashable {
    case app
    case file
    case edit
    case format
    case insert
    case view
    case help
}

/// Every command Markneat adds to the menu bar: its title, its shortcut, and its home menu. Menus and context menus
/// take titles and shortcuts from here, so a shortcut is defined once and belongs to one menu bar item.
///
/// Keys a focused text view or the sidebar needs for itself (⌘⌫, Escape, ⇧Return, the arrows, alone or with the
/// modifiers a text view moves and selects by) are never shortcuts here: menus see key equivalents before the focused
/// view does, and would take them from the text. ⌥⌘ with an arrow moves nothing in text, so it can move blocks.
package enum MenuCommand: CaseIterable {
    case about
    case checkForUpdates
    case settings
    case makeDefaultMarkdownApp
    case newFile
    case newLockedNote
    case newFolder
    case newICloudWorkspace
    case open
    case quickOpen
    case openLastICloudWorkspace
    case save
    case rename
    case revealInFinder
    case pinNote
    case lockNote
    case lockNow
    case moveToTrash
    case importFolder
    case exportWorkspace
    case exportHTML
    case exportPDF
    case pageSetup
    case printDocument
    case pasteAndMatchStyle
    case selectBlock
    case duplicate
    case find
    case findAndReplace
    case findNext
    case findPrevious
    case useSelectionForFind
    case findInWorkspace
    case showSpellingAndGrammar
    case checkDocumentNow
    case checkSpellingWhileTyping
    case checkGrammarWithSpelling
    case bold
    case italic
    case underline
    case strikethrough
    case inlineCode
    case paragraph
    case heading1
    case heading2
    case heading3
    case heading4
    case heading5
    case heading6
    case codeBlock
    case bulletedList
    case numberedList
    case taskList
    case quote
    case indent
    case outdent
    case moveBlockUp
    case moveBlockDown
    case exitCodeBlock
    case link
    case insertImage
    case insertSketch
    case insertTable
    case insertDivider
    case insertCodeBlock
    case insertTaskList
    case insertQuote
    case insertFrontMatter
    case insertTags
    case insertFootnote
    case toggleSource
    case toggleOutline
    case zoomIn
    case zoomOut
    case actualSize
    case showAllFiles
    case website
    case gitHub
    case reportIssue
    case privacyPolicy

    /// What the item says while its toggle is on, for commands whose title names the other state.
    package var alternateTitle: String? {
        switch self {
        case .toggleSource: "Show Rendered"
        case .toggleOutline: "Hide Outline"
        case .pinNote: "Unpin Note"
        case .lockNote: "Remove Lock"
        default: nil
        }
    }

    package var title: String {
        switch self {
        case .about: "About Markneat"
        case .checkForUpdates: "Check for Updates…"
        case .settings: "Settings…"
        case .makeDefaultMarkdownApp: "Make Markneat the Default Markdown App…"
        case .newFile: "New File"
        case .newLockedNote: "New Locked Note"
        case .newFolder: "New Folder"
        case .newICloudWorkspace: "New iCloud Workspace…"
        case .open: "Open…"
        case .quickOpen: "Quick Open…"
        case .openLastICloudWorkspace: "Open Last iCloud Workspace"
        case .save: "Save"
        case .rename: "Rename…"
        case .revealInFinder: PlatformWords.revealAction
        case .pinNote: "Pin Note"
        case .lockNote: "Lock Note…"
        case .lockNow: "Lock Notes Now"
        case .moveToTrash: PlatformWords.trashAction + "…"
        case .importFolder: "Import Folder into iCloud Workspace…"
        case .exportWorkspace: "Export Workspace…"
        case .exportHTML: "Export as HTML…"
        case .exportPDF: "Export as PDF…"
        case .pageSetup: "Page Setup…"
        case .printDocument: "Print…"
        case .pasteAndMatchStyle: "Paste and Match Style"
        case .selectBlock: "Select Block"
        case .duplicate: "Duplicate"
        case .find: "Find…"
        case .findAndReplace: "Find and Replace…"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .useSelectionForFind: "Use Selection for Find"
        case .findInWorkspace: "Find in Workspace…"
        case .showSpellingAndGrammar: "Show Spelling and Grammar"
        case .checkDocumentNow: "Check Document Now"
        case .checkSpellingWhileTyping: "Check Spelling While Typing"
        case .checkGrammarWithSpelling: "Check Grammar With Spelling"
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strikethrough: "Strikethrough"
        case .inlineCode: "Inline Code"
        case .paragraph: "Paragraph"
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6: "Heading \(headingLevel ?? 1)"
        case .codeBlock, .insertCodeBlock: "Code Block"
        case .bulletedList: "Bulleted List"
        case .numberedList: "Numbered List"
        case .taskList, .insertTaskList: "Task List"
        case .quote, .insertQuote: "Quote"
        case .link: "Link…"
        case .insertImage: "Image…"
        case .insertSketch: "Sketch…"
        case .insertTable: "Table"
        case .insertDivider: "Horizontal Divider"
        case .insertFrontMatter: "Property"
        case .insertTags: "Tags"
        case .insertFootnote: "Footnote"
        case .indent: "Indent"
        case .outdent: "Outdent"
        case .moveBlockUp: "Move Block Up"
        case .moveBlockDown: "Move Block Down"
        case .exitCodeBlock: "Exit Code Block"
        case .toggleSource: "Show Source"
        case .toggleOutline: "Show Outline"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .actualSize: "Actual Size"
        case .showAllFiles: "Show All Files"
        case .website: "Markneat Website"
        case .gitHub: "Markneat on GitHub"
        case .reportIssue: "Report an Issue"
        case .privacyPolicy: "Privacy Policy"
        }
    }

    package var shortcut: MenuShortcut? {
        switch self {
        case .newFile: MenuShortcut("n")
        case .newFolder: MenuShortcut("n", [.command, .shift])
        case .open: MenuShortcut("o")
        case .quickOpen: MenuShortcut("o", [.command, .shift])
        case .pageSetup: MenuShortcut("p", [.command, .shift])
        case .printDocument: MenuShortcut("p")
        case .findInWorkspace: MenuShortcut("f", [.command, .shift])
        case .toggleOutline: MenuShortcut("i", [.command, .option])
        case .openLastICloudWorkspace: MenuShortcut("l", [.command, .shift])
        case .save: MenuShortcut("s")
        case .pasteAndMatchStyle: MenuShortcut("v", [.command, .option, .shift])
        case .duplicate: MenuShortcut("d")
        case .find: MenuShortcut("f")
        case .findAndReplace: MenuShortcut("f", [.command, .option])
        case .findNext: MenuShortcut("g")
        case .findPrevious: MenuShortcut("g", [.command, .shift])
        case .showSpellingAndGrammar: MenuShortcut(":")
        case .checkDocumentNow: MenuShortcut(";")
        case .indent: MenuShortcut("]")
        case .outdent: MenuShortcut("[")
        case .moveBlockUp: MenuShortcut(KeyEquivalent.upArrow.character, [.command, .option])
        case .moveBlockDown: MenuShortcut(KeyEquivalent.downArrow.character, [.command, .option])
        case .bold: MenuShortcut("b")
        case .italic: MenuShortcut("i")
        case .underline: MenuShortcut("u")
        case .strikethrough: MenuShortcut("x", [.command, .shift])
        case .inlineCode: MenuShortcut("e")
        case .paragraph: MenuShortcut("0", [.command, .option])
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6:
            MenuShortcut(Character(String(headingLevel ?? 1)), [.command, .option])
        case .codeBlock: MenuShortcut("c", [.command, .option])
        case .bulletedList: MenuShortcut("8", [.command, .shift])
        case .numberedList: MenuShortcut("7", [.command, .shift])
        case .quote: MenuShortcut("9", [.command, .shift])
        case .link: MenuShortcut("k")
        case .insertImage: MenuShortcut("i", [.command, .shift])
        case .insertTable: MenuShortcut("t", [.command, .shift])
        case .exitCodeBlock: MenuShortcut(KeyEquivalent.return.character)
        case .toggleSource: MenuShortcut("/")
        case .settings: MenuShortcut(",")
        case .zoomIn: MenuShortcut("+")
        case .zoomOut: MenuShortcut("-")
        case .actualSize: MenuShortcut("0")
        default: nil
        }
    }

    /// A key a view handles itself, named in the item's help since the menu can't show it as a key equivalent.
    package var viewHandledKey: String? {
        switch self {
        case .moveToTrash: "⌫ or ⌘⌫ in the sidebar"
        case .rename: "Return in the sidebar"
        case .selectBlock: "Escape in the document"
        default: nil
        }
    }

    var home: MenuHome {
        switch self {
        case .about, .checkForUpdates, .settings, .makeDefaultMarkdownApp: .app
        case .pasteAndMatchStyle, .selectBlock, .duplicate, .find, .findAndReplace, .findNext, .findPrevious, .useSelectionForFind,
             .findInWorkspace, .showSpellingAndGrammar, .checkDocumentNow, .checkSpellingWhileTyping, .checkGrammarWithSpelling:
            .edit
        case .bold, .italic, .underline, .strikethrough, .inlineCode, .paragraph, .heading1, .heading2, .heading3, .heading4, .heading5,
             .heading6, .codeBlock, .bulletedList, .numberedList, .taskList, .quote, .indent, .outdent, .moveBlockUp, .moveBlockDown,
             .exitCodeBlock:
            .format
        case .link, .insertImage, .insertSketch, .insertTable, .insertDivider, .insertCodeBlock, .insertTaskList, .insertQuote, .insertFrontMatter,
             .insertTags, .insertFootnote:
            .insert
        case .toggleSource, .toggleOutline, .showAllFiles, .zoomIn, .zoomOut, .actualSize: .view
        case .website, .gitHub, .reportIssue, .privacyPolicy: .help
        default: .file
        }
    }

    /// Whether source mode answers the command too, as against only the rendered view.
    var reachesSource: Bool {
        switch self {
        case .selectBlock, .duplicate, .exitCodeBlock: false
        default: true
        }
    }

    /// A heading command's level.
    package var headingLevel: Int? {
        switch self {
        case .heading1: 1
        case .heading2: 2
        case .heading3: 3
        case .heading4: 4
        case .heading5: 5
        case .heading6: 6
        default: nil
        }
    }

    /// Where the Help menu's commands go. App Review requires the privacy policy in the app too.
    package var url: URL? {
        switch self {
        case .website: URL(string: "https://markneat.af.codes")
        case .gitHub: URL(string: "https://github.com/afollestad/markneat")
        case .reportIssue: URL(string: "https://github.com/afollestad/markneat/issues/new")
        case .privacyPolicy: URL(string: "https://markneat.af.codes/privacy.html")
        default: nil
        }
    }

    /// Shortcuts macOS and SwiftUI's own menu items already use, which a catalog shortcut must never repeat.
    static let systemShortcuts: Set<MenuShortcut> = [
        MenuShortcut("q"), MenuShortcut("w"), MenuShortcut("h"), MenuShortcut("h", [.command, .option]), MenuShortcut("m"),
        // ⌘, is Settings…, Markneat's own item in place of SwiftUI's.
        MenuShortcut("z"), MenuShortcut("z", [.command, .shift]), MenuShortcut("x"), MenuShortcut("c"),
        // ⌘E (Use Selection for Find in other apps) is Inline Code's here: Find's items carry no ⌘E.
        MenuShortcut("v"), MenuShortcut("a"), MenuShortcut("j"),
        MenuShortcut("s", [.command, .control]),
        MenuShortcut("f", [.command, .control]), MenuShortcut("t", [.command, .option]), MenuShortcut("w", [.command, .option]),
        MenuShortcut("\t", [.control]), MenuShortcut("\t", [.control, .shift])
    ]
}

extension View {
    /// The command's key equivalent, when it has one.
    @ViewBuilder
    package func menuShortcut(_ command: MenuCommand) -> some View {
        if let shortcut = command.shortcut {
            keyboardShortcut(shortcut.keyEquivalent, modifiers: shortcut.modifiers)
        } else {
            self
        }
    }
}
