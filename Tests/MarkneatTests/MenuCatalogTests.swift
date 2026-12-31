import AppKit
import MarkneatEditor
import MarkneatKit
@testable import MarkneatUI
import ObjectiveC
import SwiftUI
import Testing

@testable import Markneat

struct MenuCatalogTests {
    @Test
    func everyShortcutHasOneHome() {
        let shortcuts = MenuCommand.allCases.compactMap(\.shortcut)
        #expect(Set(shortcuts).count == shortcuts.count)
    }

    /// An iPad's menu bar drops the whole menu that repeats one (`itemTitle`).
    @Test
    func noTwoItemsWithoutAShortcutShareATitle() {
        let commands = MenuCommand.allCases.filter { $0.shortcut == nil }
        let titles = commands.map(\.itemTitle) + TableCommand.allCases.map(\.title)
        #expect(Set(titles).count == titles.count)
    }

    /// A name SF Symbols lacks shows no icon, and nothing else fails.
    @Test
    func everyFormatInsertAndTableCommandHasASymbolThatExists() {
        let commands = MenuCommand.inlineCommands + MenuCommand.blockStyleCommands + MenuCommand.listCommands
            + MenuCommand.nestingCommands + MenuCommand.insertCommands + [.moveBlockUp, .moveBlockDown, .exitCodeBlock]
        let names = commands.map { $0.symbol ?? "\($0) has none" } + TableCommand.allCases.map(\.symbolName)
        #expect(names.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }.isEmpty)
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

    /// Source mode answers only `MarkdownFormattingActions`; a command it's said to reach must be declared there.
    @Test
    func commandsReachSourceModeExactlyWhereItAnswersThem() {
        for command in MenuCommand.allCases {
            guard let action = command.editorAction else {
                continue
            }
            let declared = protocol_getMethodDescription(MarkdownFormattingActions.self, action.selector, true, true).name != nil
            #expect(command.reachesSource == declared, "\(command)")
        }
        #expect(!MenuCommand.selectBlock.reachesSource)
        #expect(!MenuCommand.duplicate.reachesSource)
    }

    @Test
    func helpCommandsLinkSomewhere() {
        for command in MenuCommand.allCases where command.home == .help {
            #expect(command.url != nil, "\(command)")
        }
    }
}
