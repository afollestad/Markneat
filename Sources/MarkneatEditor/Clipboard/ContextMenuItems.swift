import AppKit

extension NSTextView {
    /// Puts the Format and Insert `items` at the head of the context menu `menu`, before AppKit's own (Look Up, Spelling
    /// and Grammar, Writing Tools), but after its proofing items over a misspelled word or a phrase grammar flags: other
    /// Mac apps lead with a word's guesses, Ignore, and Learn.
    func insertFormattingItems(_ items: [NSMenuItem], into menu: NSMenu, for event: NSEvent) {
        guard !items.isEmpty else {
            return
        }
        // Over a word the view marks: AppKit offers guesses for any word it doesn't know, in code and links too.
        let start = marksWord(under: event) ? Self.proofingEnd(in: menu) : 0
        for (offset, item) in (items + [.separator()]).enumerated() {
            menu.insertItem(item, at: start + offset)
        }
    }

    /// Where AppKit's proofing items at the top of `menu` end, past the separator after them, or 0 without any. They're
    /// told by their actions' names (`_changeSpellingFromMenu:`, `_ignoreGrammarFromMenu:`), which AppKit doesn't
    /// promise to keep, and No Guesses Found, which does nothing: renamed, they'd follow the Format and Insert items.
    private static func proofingEnd(in menu: NSMenu) -> Int {
        var end = 0
        for (index, item) in menu.items.enumerated() where !item.isSeparatorItem {
            guard isProofing(item) else {
                break
            }
            end = index + 1
        }
        if end > 0, end < menu.items.count, menu.items[end].isSeparatorItem {
            end += 1
        }
        return end
    }

    /// Whether the character under `event` is marked misspelled, or in a phrase grammar flags.
    private func marksWord(under event: NSEvent) -> Bool {
        guard let offset = characterIndex(under: event),
              let state = layoutManager?.temporaryAttribute(.spellingState, atCharacterIndex: offset, effectiveRange: nil) as? Int else {
            return false
        }
        return state != 0
    }

    private static func isProofing(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else {
            return !item.isEnabled && item.submenu == nil
        }
        let name = NSStringFromSelector(action)
        return ["Spelling", "Grammar", "Proofreading"].contains { name.contains($0) }
    }
}

extension NSMenuItem {
    /// Shows the SF Symbol `name` beside the title; from macOS 27 AppKit hides an item's image unless it asks otherwise.
    package func showSymbol(_ name: String?) {
        image = name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        if #available(macOS 27, *) {
            preferredImageVisibility = .visible
        }
    }
}
