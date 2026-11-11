import SwiftUI

/// A key equivalent: the key and its modifiers.
struct MenuShortcut: Hashable {
    let key: Character
    let modifiers: EventModifiers

    init(_ key: Character, _ modifiers: EventModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    var keyEquivalent: KeyEquivalent {
        KeyEquivalent(key)
    }

    static func == (lhs: MenuShortcut, rhs: MenuShortcut) -> Bool {
        lhs.key == rhs.key && lhs.modifiers.rawValue == rhs.modifiers.rawValue
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers.rawValue)
    }
}

/// The menu a command lives in, the one place its shortcut shows.
enum MenuHome: Hashable {
    case app
    case file
    case view
    case help
}

/// Every command Markneat adds to the menu bar: its title, its shortcut, and its home menu. Menus and context menus
/// take titles and shortcuts from here, so a shortcut is defined once and shows in exactly one menu item.
///
/// Keys a focused text view or the sidebar needs for itself (⌘⌫, Escape, ⇧Return, the arrows) are never shortcuts
/// here: menus see key equivalents before the focused view does, and would take them from the text.
enum MenuCommand: CaseIterable {
    case about
    case newFile
    case newFolder
    case newICloudWorkspace
    case open
    case openLastICloudWorkspace
    case save
    case rename
    case revealInFinder
    case moveToTrash
    case toggleSource
    case showAllFiles
    case website
    case gitHub
    case reportIssue

    /// What the item says while its toggle is on, for commands whose title names the other state.
    var alternateTitle: String? {
        switch self {
        case .toggleSource: "Show Rendered"
        default: nil
        }
    }

    var title: String {
        switch self {
        case .about: "About Markneat"
        case .newFile: "New File"
        case .newFolder: "New Folder"
        case .newICloudWorkspace: "New iCloud Workspace…"
        case .open: "Open…"
        case .openLastICloudWorkspace: "Open Last iCloud Workspace"
        case .save: "Save"
        case .rename: "Rename…"
        case .revealInFinder: "Reveal in Finder"
        case .moveToTrash: "Move to Trash"
        case .toggleSource: "Show Source"
        case .showAllFiles: "Show All Files"
        case .website: "Markneat Website"
        case .gitHub: "Markneat on GitHub"
        case .reportIssue: "Report an Issue"
        }
    }

    var shortcut: MenuShortcut? {
        switch self {
        case .newFile: MenuShortcut("n")
        case .newFolder: MenuShortcut("n", [.command, .shift])
        case .open: MenuShortcut("o")
        case .openLastICloudWorkspace: MenuShortcut("l", [.command, .shift])
        case .save: MenuShortcut("s")
        case .toggleSource: MenuShortcut("/")
        default: nil
        }
    }

    /// A key a view handles itself, named in the item's help since the menu can't show it as a key equivalent.
    var viewHandledKey: String? {
        switch self {
        case .moveToTrash: "⌘⌫ in the sidebar"
        case .rename: "Return in the sidebar"
        default: nil
        }
    }

    var home: MenuHome {
        switch self {
        case .about: .app
        case .toggleSource, .showAllFiles: .view
        case .website, .gitHub, .reportIssue: .help
        default: .file
        }
    }

    /// Where the Help menu's commands go.
    var url: URL? {
        switch self {
        case .website: URL(string: "https://markneat.af.codes")
        case .gitHub: URL(string: "https://github.com/afollestad/markneat")
        case .reportIssue: URL(string: "https://github.com/afollestad/markneat/issues/new")
        default: nil
        }
    }

    /// Shortcuts macOS and SwiftUI's own menu items already use, which a catalog shortcut must never repeat.
    static let systemShortcuts: Set<MenuShortcut> = [
        MenuShortcut("q"), MenuShortcut("w"), MenuShortcut("h"), MenuShortcut("h", [.command, .option]), MenuShortcut("m"),
        MenuShortcut(","), MenuShortcut("z"), MenuShortcut("z", [.command, .shift]), MenuShortcut("x"), MenuShortcut("c"),
        MenuShortcut("v"), MenuShortcut("a"), MenuShortcut("f"), MenuShortcut("g"), MenuShortcut("g", [.command, .shift]),
        MenuShortcut("e"), MenuShortcut("j"), MenuShortcut(";"), MenuShortcut(":"), MenuShortcut("s", [.command, .control]),
        MenuShortcut("f", [.command, .control]), MenuShortcut("t", [.command, .option]), MenuShortcut("w", [.command, .option]),
        MenuShortcut("\t", [.control]), MenuShortcut("\t", [.control, .shift])
    ]
}

extension View {
    /// The command's key equivalent, when it has one.
    @ViewBuilder
    func menuShortcut(_ command: MenuCommand) -> some View {
        if let shortcut = command.shortcut {
            keyboardShortcut(shortcut.keyEquivalent, modifiers: shortcut.modifiers)
        } else {
            self
        }
    }
}
