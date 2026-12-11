import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Link reference definitions as they're typed in: the blocks that name them show their links anew.
extension EditorWindowTests {
    /// Typing in a definition's label re-shows a paragraph naming it, which the edit didn't touch, and undo shows it
    /// linked again.
    @Test
    func typingInADefinitionRelinksWhatShows() {
        let editing = Editing("[foo]: /url\n\nSee [foo] here.\n")
        defer { editing.close() }
        let shown = { editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock.string }
        #expect(shown() == "See foo here.")
        editing.place(0, 4)
        editing.type("d")
        #expect(editing.text(0) == "[food]: /url")
        #expect(shown() == "See [foo] here.")
        editing.list.undo()
        #expect(shown() == "See foo here.")
    }

    /// A block scrolled away when its definition changes shows the change once it's back, not a render kept from before.
    @Test
    func aBlockScrolledAwayShowsItsDefinitionsChange() {
        let filler = (1...60).map { "Filler paragraph \($0).\n\n" }.joined()
        let editing = Editing("[foo]: /url\n\n" + filler + "See [foo] here.\n")
        defer { editing.close() }
        let last = editing.document.leaves.count - 1
        let item = editing.list.engine.index.firstItem(ofLeaf: last)
        editing.list.engine.reveal(item)
        editing.list.tile()
        #expect(editing.list.engine.mounted[item]?.view.textBlock.string == "See foo here.")
        editing.list.engine.reveal(0)
        editing.list.tile()
        #expect(editing.list.engine.mounted[item] == nil)
        editing.place(0, 4)
        editing.type("d")
        editing.list.engine.reveal(item)
        editing.list.tile()
        #expect(editing.list.engine.mounted[item]?.view.textBlock.string == "See [foo] here.")
    }

    /// A table row re-shown for its definition's change gets columns sized for what it shows now, as opening the file
    /// would give them, not the ones sized for its link.
    @Test
    func aRowRelinkedSizesItsColumnsAnew() throws {
        let table = "| h |\n|---|\n| [a long enough link text][foo] |\n"
        let editing = Editing("[foo]: /url\n\n" + table)
        defer { editing.close() }
        let last = editing.document.leaves.count - 1
        let layout = { (editing: Editing) in editing.list.engine.mounted.values.first { $0.leaf == last }?.view.textBlock.tableLook?.layout }
        let linked = try #require(layout(editing))
        editing.place(0, 4)
        editing.type("d")
        let opened = Editing("[food]: /url\n\n" + table)
        defer { opened.close() }
        let unlinked = try #require(layout(opened))
        #expect(linked != unlinked)
        #expect(layout(editing) == unlinked)
    }
}
