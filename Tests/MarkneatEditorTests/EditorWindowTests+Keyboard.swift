import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
import MarkneatEditorCore

/// Where an editor says it has the keyboard (`EditorKeyboard`), which the app's Format, Insert, and Find commands follow.
extension EditorWindowTests {
    /// The rendered view's text is its blocks and its canvas; its find bar is its own place, and a link's card, though
    /// over the view, isn't the view's at all.
    @Test
    func theRenderedViewTellsWhereItHasTheKeyboard() throws {
        let editing = Editing("See [docs](https://docs.example) here.\n\nMore.\n")
        defer { editing.close() }
        editing.place(0, 1)
        #expect(editing.controller.keyboard == .text)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 2))
        #expect(editing.window.firstResponder === editing.list.canvas)
        #expect(editing.controller.keyboard == .text)

        editing.place(0, 6)
        editing.list.engine.editLink()
        let card = try #require(editing.list.engine.linkCard?.overlay as? NSView)
        card.layoutSubtreeIfNeeded()
        let cardField = try #require(Self.firstView(NSTextField.self, in: card))
        #expect(editing.window.makeFirstResponder(cardField))
        #expect(editing.controller.keyboard == nil)

        let show = NSMenuItem()
        show.tag = NSTextFinder.Action.showFindInterface.rawValue
        editing.list.performFindAction(show)
        let bar = try #require(editing.list.findBarView)
        let search = try #require(Self.firstView(NSTextField.self, in: bar))
        #expect(editing.window.makeFirstResponder(search))
        #expect(editing.controller.keyboard == .findBar)
        let elsewhere = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        editing.window.contentView?.addSubview(elsewhere)
        #expect(editing.window.makeFirstResponder(elsewhere))
        #expect(editing.controller.keyboard == nil)
    }

    @Test
    func sourceModeTellsWhereItHasTheKeyboard() throws {
        let controller = SourceEditorController()
        controller.load("Text.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        #expect(host.makeFirstResponder(textView))
        #expect(controller.keyboard == .text)
        #expect(host.makeFirstResponder(nil))
        #expect(controller.keyboard == nil)
    }

    /// Move Block reads only the selection's edges, which tell where nothing can move past: a whole large file (⌘A) moves
    /// neither way, and its first blocks can move down but not up.
    @Test
    func moveBlockReadsTheSelectionsEdges() {
        let blocks = EditorLimits.validatedBlocks + 1
        let editing = Editing(String(repeating: "Para.\n\n", count: blocks))
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: blocks - 1, offset: 5))
        #expect(!Self.validates(#selector(MarkdownEditorActions.moveBlockUp(_:)), in: editing))
        #expect(!Self.validates(#selector(MarkdownEditorActions.moveBlockDown(_:)), in: editing))
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 2, offset: 5))
        #expect(!Self.validates(#selector(MarkdownEditorActions.moveBlockUp(_:)), in: editing))
        #expect(Self.validates(#selector(MarkdownEditorActions.moveBlockDown(_:)), in: editing))
        // None of them is a list item.
        #expect(!Self.validates(#selector(MarkdownEditorActions.indentListItem(_:)), in: editing))
        #expect(!Self.validates(#selector(MarkdownEditorActions.outdentListItem(_:)), in: editing))
    }

    /// Indent asks whether the item the caret is in follows another in its list, reading back to the item's first
    /// block from a later one: the paragraph after an item's nested list is in that outer item, not the nested one.
    @Test(arguments: [(1, false), (3, true), (4, false), (5, true), (6, true), (7, false), (8, true)])
    func indentAsksTheCaretsItem(leaf: Int, indents: Bool) {
        // `*` starts a list of its own, whose first item can't indent.
        let editing = Editing("- one\n\n  more one\n- two\n\n  more two\n  - nested\n  - nested too\n\n  after nested\n\n* a\n* b\n")
        defer { editing.close() }
        let texts = (0..<editing.document.leaves.count).map(editing.text)
        #expect(texts == ["one", "more one", "two", "more two", "nested", "nested too", "after nested", "a", "b"])
        editing.place(leaf, 1)
        #expect(Self.validates(#selector(MarkdownEditorActions.indentListItem(_:)), in: editing) == indents)
    }

    private static func validates(_ action: Selector, in editing: Editing) -> Bool {
        editing.list.validateEditItem(NSMenuItem(title: "", action: action, keyEquivalent: ""), inBlock: false) == true
    }

    static func firstView<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        (view as? View) ?? view.subviews.lazy.compactMap { firstView(type, in: $0) }.first
    }
}
