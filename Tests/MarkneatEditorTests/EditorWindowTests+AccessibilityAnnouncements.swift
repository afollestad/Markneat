import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// What VoiceOver is told that the text doesn't say: where a list key left an item, and a link's card a click showed.
extension EditorWindowTests {
    /// What VoiceOver was told after `body`, once the edit's own notices have gone (the announcement waits for them).
    private static func announced(_ editing: Editing, after body: () -> Void) async -> String? {
        editing.list.lastAnnouncement = nil
        body()
        for _ in 0..<20 where editing.list.lastAnnouncement == nil {
            await Task.yield()
        }
        return editing.list.lastAnnouncement
    }

    /// Tab and ⇧Tab tell an item's new level, or that it left the list; Return tells the new item it starts, or that an
    /// empty one left the list; a plain paragraph's Return tells nothing.
    @Test
    func listKeysTellWhereTheItemWent() async throws {
        let editing = Editing("- a\n- b\n\n1. one\n2. two\n\nPlain text.\n")
        defer { editing.close() }
        editing.place(1, 0)
        #expect(await Self.announced(editing) { editing.press(#selector(NSResponder.insertTab(_:))) } == "Bullet, level 2")
        #expect(await Self.announced(editing) { editing.press(#selector(NSResponder.insertBacktab(_:))) } == "Bullet, level 1")
        #expect(await Self.announced(editing) { editing.press(#selector(NSResponder.insertBacktab(_:))) } == "Out of list")
        editing.place(3, 3)
        #expect(await Self.announced(editing) { editing.press(#selector(NSResponder.insertNewline(_:))) } == "3, level 1")
        #expect(await Self.announced(editing) { editing.press(#selector(NSResponder.insertNewline(_:))) } == "Out of list")
        let plain = editing.document.leaves.count - 1
        editing.place(plain, 5)
        #expect(await Self.announced(editing) { editing.press(#selector(NSResponder.insertNewline(_:))) } == nil)
        // Tab over several items, the first of which goes no deeper: where the next one went.
        let several = Editing("- a\n- b\n- c\n")
        defer { several.close() }
        several.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 2, offset: 1))
        #expect(await Self.announced(several) { several.list.engine.shiftSelectedItems(outward: false) } == "Bullet, level 2")
    }

    /// Backspace at an item's start tells what it became: a task's box gone, a bullet; another item's marker gone, more
    /// of the item above; a quote's first block, out of the quote.
    @Test
    func backspaceAtAStartTellsWhatTheBlockBecame() async throws {
        let editing = Editing("- [ ] task\n\n- a\n  - b\n\n> quoted\n")
        defer { editing.close() }
        editing.place(0, 0)
        let backspace = #selector(NSResponder.deleteBackward(_:))
        #expect(await Self.announced(editing) { editing.press(backspace) } == "Bullet, level 1")
        editing.place(2, 0)
        #expect(await Self.announced(editing) { editing.press(backspace) } == "Part of the item above, level 1")
        editing.place(3, 0)
        #expect(await Self.announced(editing) { editing.press(backspace) } == "Out of quote")
        // A quote inside an item, left: the item stays.
        let quoted = Editing("- item\n\n  > quoted\n")
        defer { quoted.close() }
        quoted.place(1, 0)
        #expect(await Self.announced(quoted) { quoted.press(backspace) } == "Out of quote")
        // Return in a quote inside an item: another paragraph of both, nothing to tell.
        let inItem = Editing("- > quoted\n")
        defer { inItem.close() }
        inItem.place(0, 6)
        #expect(await Self.announced(inItem) { inItem.press(#selector(NSResponder.insertNewline(_:))) } == nil)
    }

    /// A click on a link shows its card with the keyboard left in the text, so VoiceOver is told the card is there and
    /// how to reach it.
    @Test
    func aClickedLinksCardIsTold() async throws {
        let editing = Editing("See [Apple](https://apple.com) now.\n")
        defer { editing.close() }
        editing.place(0, 6)
        let view = try #require(editing.focused)
        let told = await Self.announced(editing) { editing.list.engine.clickedLink(in: view, at: 6) }
        #expect(editing.list.engine.linkCard != nil)
        #expect(told == "Link card, https://apple.com. Command-K edits the link.")
    }
}
