import AppKit
import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Editing in a table's cells as in a paragraph's text: links (⌘K, a click's card, an address pasted over text), typed
/// Markdown, the slash menu, and images; and the keys that keep to a cell (⌥⌫ and ⌥⌦ at its edges, a line break inside raw
/// HTML).
extension EditorWindowTests {
    private static func typeEach(_ text: String, in editing: Editing) {
        for character in text {
            editing.type(String(character))
        }
    }

    /// ⌘K links the text selected in a cell and edits the link at a caret in one, a click on it shows its card, an
    /// address pasted over a cell's text links it, and Markdown typed in a cell takes its style; across cells, there's no
    /// link to make.
    @Test
    func linksAndTypedMarkdownWorkInACell() throws {
        let editing = Editing("| Name | Site |\n| - | - |\n| apples | shop |\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 2, offset: 7), focus: DocumentPosition(index: 2, offset: 11))
        editing.list.engine.editLink()
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        host.rootView.onApply("shop", "https://shop.example")
        #expect(editing.markdown == "| Name | Site |\n| - | - |\n| apples | [shop](https://shop.example) |\n")

        editing.place(2, 9)
        editing.list.engine.editLink()
        #expect(editing.list.engine.linkCard?.existing?.destination == "https://shop.example")
        let edit = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        edit.rootView.onApply("store", "https://shop.example")
        #expect(editing.markdown == "| Name | Site |\n| - | - |\n| apples | [store](https://shop.example) |\n")
        try editing.clickText(2, 9)
        #expect(editing.list.engine.isLinkCardPassive)
        editing.list.engine.closeLinkCard()

        editing.list.engine.select(anchor: DocumentPosition(index: 2, offset: 3), focus: DocumentPosition(index: 2, offset: 9))
        #expect(editing.list.engine.linkableLeaf() == nil)

        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://apples.example", forType: .string)
        editing.list.engine.select(anchor: DocumentPosition(index: 2, offset: 0), focus: DocumentPosition(index: 2, offset: 6))
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == "| Name | Site |\n| - | - |\n| [apples](https://apples.example) | [store](https://shop.example) |\n")

        editing.place(0, 4)
        Self.typeEach(" **all**", in: editing)
        #expect(editing.text(0) == "Name all\tSite")
        #expect(editing.markdown.hasPrefix("| Name **all** | Site |\n"))
    }

    /// A triple-click in a cell selects its text without the break after it, so ⌘K links it, as does an address pasted
    /// over it; in the last cell too.
    @Test
    func aTripleClickedCellTakesALink() throws {
        let editing = Editing("| apples | shop |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let cells = view.cellRanges
        for (column, offset) in [(0, 2), (1, 9)] {
            #expect(view.selectionRange(forProposedRange: NSRange(location: offset, length: 0), granularity: .selectByParagraph) == cells[column])
        }
        view.setSelectedRange(view.selectionRange(forProposedRange: NSRange(location: 2, length: 0), granularity: .selectByParagraph))
        editing.list.engine.editLink()
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        host.rootView.onApply("apples", "https://apples.example")
        #expect(editing.markdown == "| [apples](https://apples.example) | shop |\n| - | - |\n")

        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://shop.example", forType: .string)
        let row = try #require(editing.focused)
        let last = NSRange(location: row.cellRanges[1].location, length: 0)
        row.setSelectedRange(row.selectionRange(forProposedRange: last, granularity: .selectByParagraph))
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == "| [apples](https://apples.example) | [shop](https://shop.example) |\n| - | - |\n")
    }

    /// An address pasted over a cell's address replaces it, as in a paragraph, rather than linking one to the other.
    @Test
    func anAddressPastedOverACellsAddressReplacesIt() {
        let editing = Editing("| apples | https://old.example |\n| - | - |\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://new.example", forType: .string)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 7), focus: DocumentPosition(index: 0, offset: 26))
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == "| apples | https://new.example |\n| - | - |\n")
    }

    /// `/` as an empty cell's text offers what a cell takes, a link, whose card opens once the `/` goes; the menu goes
    /// once the caret leaves the cell.
    @Test
    func theSlashMenuInACellOffersALink() throws {
        let editing = Editing("| a | b |\n| - | - |\n| c |  |\n")
        defer { editing.close() }
        editing.place(2, 2)
        editing.type("/")
        let menu = try #require(editing.list.engine.slashMenu)
        #expect(menu.column == 1)
        #expect(menu.model.rows.map(\.title) == ["Link"])
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.list.engine.slashMenu == nil)
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        host.rootView.onApply("site", "https://site.example")
        #expect(editing.markdown == "| a | b |\n| - | - |\n| c | [site](https://site.example) |\n")

        editing.place(0, 4)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.type("/")
        #expect(editing.list.engine.slashMenu?.column == 1)
        // An input method's clause selected in the cell keeps it; the caret leaving the cell closes it.
        let view = try #require(editing.focused)
        let none = NSRange(location: NSNotFound, length: 0)
        view.setMarkedText("りんく", selectedRange: NSRange(location: 0, length: 3), replacementRange: none)
        #expect(editing.list.engine.slashMenu != nil)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: none)
        view.unmarkText()
        #expect(editing.list.engine.slashMenu != nil)
        editing.focused?.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(editing.list.engine.slashMenu == nil)
        #expect(editing.markdown.hasPrefix("| a | / |\n"))
    }

    /// Images pasted, or chosen in Insert ▸ Image, at a cell's caret go in that cell, as they go in a paragraph: several
    /// chosen together go on lines of the cell, the first joining the text at the caret.
    @Test
    func imagesGoInACell() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        let png = try Self.png(width: 4, height: 4)
        try png.write(to: shot)
        let editing = Editing("| Name | Photo |\n| - | - |\n| apples |  |\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setData(png, forType: .png)
        editing.place(2, 7)
        #expect(editing.list.engine.takesImages)
        editing.list.engine.paste(asPlainText: false)
        let wentIn = await editing.list.engine.imageImport?.value
        #expect(wentIn == true)
        #expect(editing.markdown == "| Name | Photo |\n| - | - |\n| apples | ![](assets/image.png) |\n")
        editing.list.engine.insert([shot, shot].map(ImageImport.file))
        let bothWentIn = await editing.list.engine.imageImport?.value
        #expect(bothWentIn == true)
        #expect(editing.markdown == "| Name | Photo |\n| - | - |\n| apples | ![](assets/image.png)![shot](shot.png)<br>![shot](shot.png) |\n")
        #expect(editing.document.leaves.count == 3)
    }

    /// ⌥⌫ and ⌥⌦ that AppKit would take on over a cell's edge, into the cell before or after, take what they reach of the
    /// caret's cell (its opening punctuation, its closing one), and nothing at the edge itself.
    @Test
    func wordDeletionsKeepToTheCaretsCell() throws {
        let editing = Editing("| abc. | ($5 |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.press(#selector(NSResponder.deleteWordForward(_:)))
        #expect(editing.text(0) == "abc\t($5")
        editing.place(0, 5)
        editing.press(#selector(NSResponder.deleteWordBackward(_:)))
        #expect(editing.text(0) == "abc\t$5")
        editing.place(0, 4)
        editing.press(#selector(NSResponder.deleteWordBackward(_:)))
        editing.place(0, 3)
        editing.press(#selector(NSResponder.deleteWordForward(_:)))
        #expect(editing.markdown == "| abc | $5 |\n| - | - |\n")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "| abc. | ($5 |\n| - | - |\n")
    }

    /// A line break typed in a cell's raw HTML, which its line can't hold, is refused; outside it, it's a break.
    @Test
    func aLineBreakInACellsRawHTMLIsRefused() throws {
        let markdown = "| a<span title=\"t\">b</span> | c |\n| - | - |\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 7)
        editing.press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        editing.sendReturn(.shift)
        #expect(editing.markdown == markdown)
        #expect(editing.focused?.string == "a<span title=\"t\">b</span>\nc\n")
        editing.place(0, 1)
        editing.press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        #expect(editing.markdown == "| a<br><span title=\"t\">b</span> | c |\n| - | - |\n")
    }

    /// Format ▸ Table's alignment acts on the column the caret shows in, though a save left the cell before it shorter in
    /// the model (a space at its end, which Markdown can't hold).
    @Test
    func aligningFollowsTheColumnTheCaretShowsIn() throws {
        let editing = Editing("| a | b |\n| - | :-: |\n| x | y |\n")
        defer { editing.close() }
        editing.place(2, 1)
        editing.type(" ")
        Self.readBackAsSaved(editing, leaf: 2)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 2, length: 0))
        #expect(editing.list.engine.canApplyTableCommand(.alignCenter))
        editing.list.engine.applyTableCommand(.alignCenter)
        // The space the row showed goes with it, as with any command on the row.
        #expect(editing.markdown == "| a | b |\n| :-: | :-: |\n| x  | y |\n")
        #expect(!editing.list.engine.canApplyTableCommand(.alignCenter))
    }

    /// A link chosen in a cell's slash menu goes in that cell though a save since the `/` trimmed a space the cell before
    /// still shows; the commit takes that space back (`takeModelText(into:)`), written as the cell's padding, which reads
    /// back as the same cell.
    @Test
    func theSlashMenusLinkGoesInItsCellAfterASave() throws {
        let editing = Editing("| a | b | c |\n| - | - | - |\n| x |  | z |\n")
        defer { editing.close() }
        var session = editing.document
        editing.controller.commit = { change, _ in
            change(&session)
            return session
        }
        editing.place(2, 1)
        editing.type(" ")
        editing.press(#selector(NSResponder.insertTab(_:)))
        editing.type("/")
        #expect(editing.list.engine.slashMenu?.column == 1)
        session = MarkdownSerializer.serialize(session).document
        editing.press(#selector(NSResponder.insertNewline(_:)))
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        host.rootView.onApply("L", "https://l.example")
        #expect(String(utf8: MarkdownSerializer.serialize(session).bytes) == "| a | b | c |\n| - | - | - |\n| x  | [L](https://l.example) | z |\n")
    }

    /// Tab after a lone `/` in a cell is the table's: the menu goes, the `/` stays, and the next cell is selected.
    @Test
    func tabAfterASlashInACellGoesOn() throws {
        let editing = Editing("| a | b |\n| - | - |\n|  | c |\n")
        defer { editing.close() }
        editing.place(2, 0)
        editing.type("/")
        #expect(editing.list.engine.slashMenu != nil)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.list.engine.slashMenu == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 2, length: 1))
        #expect(editing.markdown == "| a | b |\n| - | - |\n| / | c |\n")
    }

    /// Cut alone, a cell's line break pastes back.
    @Test
    func aCellsLoneBreakPastesBack() throws {
        let editing = Editing("| c<br>e | d |\n| - | - |\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.place(0, 0)
        editing.focused?.setSelectedRange(NSRange(location: 1, length: 1))
        editing.list.engine.cutSelection()
        #expect(editing.markdown == "| ce | d |\n| - | - |\n")
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == "| c<br>e | d |\n| - | - |\n")
    }
}
