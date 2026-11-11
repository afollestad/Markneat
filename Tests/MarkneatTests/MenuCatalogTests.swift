import SwiftUI
import Testing

@testable import Markneat

struct MenuCatalogTests {
    @Test
    func everyShortcutHasOneHome() {
        let shortcuts = MenuCommand.allCases.compactMap(\.shortcut)
        #expect(Set(shortcuts).count == shortcuts.count)
    }

    @Test
    func noShortcutRepeatsOneMacOSAlreadyUses() {
        let clashes = MenuCommand.allCases.filter { command in
            command.shortcut.map(MenuCommand.systemShortcuts.contains) ?? false
        }
        #expect(clashes.isEmpty)
    }

    /// Menus see key equivalents before the focused view, so these would never reach the text or the sidebar.
    @Test
    func keysViewsHandleThemselvesAreNeverShortcuts() {
        let viewKeys: Set<MenuShortcut> = [
            MenuShortcut("\u{8}"), MenuShortcut("\u{7F}"), MenuShortcut("\u{1B}", []), MenuShortcut("\r", .shift)
        ]
        #expect(MenuCommand.allCases.allSatisfy { $0.shortcut.map { !viewKeys.contains($0) } ?? true })
        #expect(MenuCommand.moveToTrash.shortcut == nil)
        #expect(MenuCommand.moveToTrash.viewHandledKey != nil)
    }

    @Test
    func helpCommandsLinkSomewhere() {
        for command in MenuCommand.allCases where command.home == .help {
            #expect(command.url != nil, "\(command)")
        }
    }
}
