import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// Front matter shown as the header over item 0, and its YAML shown in its place to edit.
extension EditorWindowTests {
    nonisolated private static let tagged = "---\ntitle: Trip\ntags: [lisbon, food]\nabout: {a: b}\n---\n\nBody text.\n"

    private static func header(_ editing: Editing) throws -> BlockListEngine.FrontMatterHeaderSession {
        try #require(editing.list.engine.frontMatterHeader)
    }

    /// The header shows the document's front matter as the list shows it now, in a slot as tall as a hosting controller
    /// made afresh for that measures it.
    private static func expectSlotFitsHeader(_ editing: Editing, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let list = editing.list
        let view = try #require(Self.view(editing, leaf: 0), sourceLocation: sourceLocation)
        let header = try Self.header(editing)
        let fields = try #require(editing.document.frontMatterFields(), sourceLocation: sourceLocation)
        let content = FrontMatterHeaderContent(fields: fields, isEditable: list.isEditable, theme: list.theme)
        #expect(header.host.content == content, sourceLocation: sourceLocation)
        let fresh = NSHostingController(rootView: FrontMatterHeaderHost.header(content, actions: FrontMatterHeaderActions()))
        let height = fresh.sizeThatFits(in: NSSize(width: view.frame.width, height: .greatestFiniteMagnitude)).height.rounded(.up)
        #expect(view.isHidden && !header.host.isHidden && view.host == nil, sourceLocation: sourceLocation)
        #expect(header.host.frame == view.frameInList, sourceLocation: sourceLocation)
        #expect(view.frame.height == height, sourceLocation: sourceLocation)
    }

    @Test
    func aTagsRemoveButtonTakesAClickBesideItsGlyph() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        let host = try #require(Self.header(editing).host as? FrontMatterHeaderHost)
        host.layoutSubtreeIfNeeded()
        // The leading button in the tags' row: the first tag's ✕.
        let button = try #require(Self.buttons(in: host).filter { host.convert($0.bounds, from: $0).midY < editing.list.theme.pointsPerEm }.min {
            host.convert($0.bounds, from: $0).minX < host.convert($1.bounds, from: $1).minX
        })
        // Past the ✕'s glyph, about half an em tall, but within its padding.
        let frame = host.convert(button.bounds, from: button)
        let beside = NSPoint(x: frame.midX, y: frame.midY - 0.4 * editing.list.theme.pointsPerEm)
        let hit = try #require(host.hitTest(host.convert(beside, to: host.superview)))
        #expect(hit === button || hit.isDescendant(of: button))
    }

    private static func buttons(in view: NSView) -> [NSView] {
        (String(describing: Swift.type(of: view)).contains("Button") ? [view] : []) + view.subviews.flatMap(buttons(in:))
    }

    /// With only tags, the header is their row alone; Add Property's row shows with the new property's inputs.
    @Test
    func aPropertiesRowShowsOnlyWithProperties() throws {
        let editing = Editing("---\ntags: [lisbon]\n---\n\nBody text.\n")
        defer { editing.close() }
        let view = try #require(Self.view(editing, leaf: 0))
        let theme = editing.list.theme
        let tagsOnly = view.frame.height
        #expect(tagsOnly < theme.frontMatterTagHeight + theme.pointsPerEm * (EditorMetrics.frontMatterDividerGap + 1))
        editing.list.engine.beginAddingFrontMatterField()
        #expect(try Self.editingInput(editing) == .newField)
        #expect(view.frame.height > tagsOnly + theme.pointsPerEm * 2)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(view.frame.height == tagsOnly)
    }

    @Test
    func theSlotFollowsWhatTheHeaderShows() throws {
        let editing = Editing("---\ntitle: Trip\n---\n\nBody text.\n")
        defer { editing.close() }
        try Self.expectSlotFitsHeader(editing)
        let one = try #require(Self.view(editing, leaf: 0)).frame.height
        editing.list.engine.editFrontMatterSource()
        editing.type("\na: 1\nb: 2\nc: 3")
        editing.place(1, 0)
        try Self.expectSlotFitsHeader(editing)
        #expect(try #require(Self.view(editing, leaf: 0)).frame.height > one)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer(Self.tagged)), keepingPlace: false)
        try Self.expectSlotFitsHeader(editing)
        editing.list.setTheme(EditorTheme(textSize: 22, accent: Self.accent))
        try Self.expectSlotFitsHeader(editing)
        editing.list.isEditable = false
        try Self.expectSlotFitsHeader(editing)
    }

    @Test(arguments: [false, true])
    func theHeaderGoesWithItsDocument(toNone: Bool) throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.list.setDocument(toNone ? nil : MarkdownParser.parse(SourceBuffer("")), keepingPlace: false)
        #expect(try Self.header(editing).host.isHidden)
    }

    /// A caret asked for at either end of the front matter (the start, or back from source mode's blank line below it)
    /// goes below the header, or with nothing below, into its YAML; one asked for inside the YAML stays there.
    @Test
    func aCaretAtTheStartGoesBelowTheHeader() {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.controller.placeCaretAtStart()
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        editing.place(1, 3)
        editing.controller.placeCaret(at: DocumentPosition(index: 0, offset: editing.list.engine.length(ofLeaf: 0)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.controller.placeCaret(at: DocumentPosition(index: 0, offset: 10))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 10))
        let alone = Editing("---\ntitle: Trip\n---\n")
        defer { alone.close() }
        alone.controller.placeCaretAtStart()
        #expect(alone.caret == DocumentPosition(index: 0, offset: 0))
    }

    @Test
    func frontMatterShowsAsTheHeaderOverItsSlot() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        let view = try #require(Self.view(editing, leaf: 0))
        let header = try Self.header(editing)
        #expect(view.isHidden && view.rendered?.appearance == .frontMatterHeader)
        #expect(!header.host.isHidden && header.host.frame == view.frame)
        let list = editing.list
        #expect(abs(list.engine.index.height(ofItem: 0) - list.engine.index.gap(ofItem: 0) - Double(view.frame.height)) < 0.5)
        try Self.expectSlotFitsHeader(editing)
        let content = header.host.content
        #expect(content.tags == ["lisbon", "food"])
        #expect(content.rows.map(\.id.key) == ["title", "about"])
        #expect(content.rows.map(\.isFixed) == [false, true])
        #expect(content.isEditable)
        #expect(!list.engine.takesCaret(0) && !list.engine.holdsCaret(0))
    }

    @Test
    func editYAMLShowsTheSourceUntilTheKeyboardLeaves() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        let yaml = "---\ntitle: Trip\ntags: [lisbon, food]\nabout: {a: b}\n---"
        #expect(editing.focused?.string == yaml)
        #expect(editing.caret == DocumentPosition(index: 0, offset: yaml.utf16.count - 4))
        #expect(try Self.header(editing).host.isHidden)
        editing.place(1, 0)
        let view = try #require(Self.view(editing, leaf: 0))
        let host = try #require(Self.header(editing).host as? FrontMatterHeaderHost)
        #expect(view.isHidden && !host.isHidden)
    }

    @Test(arguments: [true, false], [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveRight(_:))])
    func escInTheYAMLShowsTheHeaderAgain(withBody: Bool, key: Selector) throws {
        let editing = Editing(withBody ? Self.tagged : "---\ntitle: Trip\n---\n")
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        #expect(try !Self.header(editing).host.isHidden)
        #expect(editing.window.firstResponder === editing.list.canvas)
        let start = DocumentPosition(index: 0, offset: 0)
        #expect(editing.list.engine.selection == DocumentSelection(anchor: start, focus: start))
        editing.list.canvas.doCommand(by: key)
        if withBody {
            #expect(editing.focused === Self.view(editing, leaf: 1))
            #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        } else {
            #expect(editing.window.firstResponder === editing.list.canvas)
        }
    }

    @Test
    func aPasteAfterEscInTheYAMLGoesBelowTheHeader() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("Pasted words, ", forType: .string)
        editing.list.engine.editFrontMatterSource()
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        #expect(editing.list.canvas.validateUserInterfaceItem(paste))
        editing.list.canvas.paste(nil)
        #expect(editing.markdown.hasSuffix("---\n\nPasted words,Body text.\n"))
    }

    @Test
    func pasteTakesAnImageOnlyClipboardAfterEscInTheYAML() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setData(try Self.png(width: 4, height: 4), forType: .png)
        editing.list.engine.editFrontMatterSource()
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        #expect(editing.list.canvas.validateUserInterfaceItem(paste))
    }

    @Test
    func pasteIsOffAfterEscInYAMLWithNothingBelow() throws {
        let editing = Editing("---\ntitle: Trip\n---\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("Pasted", forType: .string)
        editing.list.engine.editFrontMatterSource()
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        #expect(!editing.list.canvas.validateUserInterfaceItem(paste))
    }

    @Test
    func escInTallYAMLShowsTheHeader() throws {
        let tags = (0..<160).map { "  - tag\($0)" }.joined(separator: "\n")
        let body = (0..<80).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let editing = Editing("---\ntitle: Trip\ntags:\n\(tags)\n---\n\n\(body)\n")
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        let host = try #require(Self.header(editing).host as? FrontMatterHeaderHost)
        #expect(!host.isHidden && editing.list.contentView.bounds.intersects(host.frame))
        try #require(host.frame.height > editing.list.contentView.bounds.height)
        // Past the header, taller than the view, to the caret below it.
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        let below = try #require(Self.view(editing, leaf: 1))
        #expect(editing.list.contentView.bounds.intersects(below.frameInList))
    }

    @Test
    func downScrollsAfterEscOnceTheHeaderIsScrolledAway() throws {
        let body = (0..<200).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let editing = Editing(Self.tagged + "\n" + body + "\n")
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        editing.list.engine.scroll(toLeaf: 100)
        let before = editing.list.contentView.bounds.minY
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(editing.list.contentView.bounds.minY > before)
        #expect(editing.window.firstResponder === editing.list.canvas)
    }

    @Test
    func downScrollsAReadOnlyNoteAfterAClickAboveItsHeader() throws {
        let body = (0..<200).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let editing = Editing(Self.tagged + "\n" + body + "\n")
        defer { editing.close() }
        editing.list.isEditable = false
        let geometry = editing.list.engine.columnGeometry()
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: geometry.leading + 20, y: geometry.top - 2), to: nil))
        let before = editing.list.contentView.bounds.minY
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(editing.list.contentView.bounds.minY > before)
    }

    @Test
    func escInYAMLTheHeaderCantShowSelectsIt() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        editing.place(0, 4)
        editing.type("oops\n")
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 0, focus: 0))
    }

    /// An edit to the YAML, and undoing it once the header shows again, show in the header.
    @Test
    func theHeaderFollowsEditsToItsYAML() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        editing.place(0, 15)
        editing.type(" Home")
        editing.place(1, 0)
        let header = try Self.header(editing)
        #expect(header.host.content.rows.first?.value == "Trip Home")
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        editing.controller.undoManager.undo()
        editing.place(1, 0)
        #expect(header.host.content.rows.first?.value == "Trip")
        #expect(editing.markdown == Self.tagged)
        Self.expectViewsMatchModel(editing)
    }

    /// The YAML's view, in a code host while it had the caret, leaves it as the caret goes to a rendered block (by a
    /// click, or ↓ into a footnote), whose source shows before the YAML's view lets the keyboard go.
    @Test(arguments: [false, true])
    func leavingTheYAMLForARenderedBlockShowsTheHeaderInItsSlot(byKeys: Bool) throws {
        let below = byKeys ? "[^1]: A note.\n\nBody.[^1]" : "<div>Hi</div>"
        let editing = Editing("---\ntitle: Trip\n---\n\n\(below)\n\nEnd.\n")
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        if byKeys {
            editing.press(#selector(NSResponder.moveDown(_:)))
            editing.press(#selector(NSResponder.moveDown(_:)))
            #expect(editing.caret?.index == 1)
        } else {
            editing.list.engine.clickedWholeBlock(at: DocumentPosition(index: 1, offset: 0))
            #expect(editing.caret?.index == 1)
        }
        try Self.expectSlotFitsHeader(editing)
    }

    /// Undoing a Replace All in the YAML, from the find bar with or without a match selected, leaves a caret below the
    /// header rather than in its YAML or nowhere.
    @Test(arguments: [false, true])
    func undoingAReplaceInTheYAMLLeavesTheCaretBelow(selected: Bool) throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        try Self.focusFindBar(editing)
        if selected {
            editing.list.engine.selectFound(Self.match("Trip", inLeaf: 0, editing))
        }
        editing.list.replaceAll(editing.list.findMatches(of: "Trip"), with: "Home")
        try #require(editing.markdown.contains("title: Home"))
        editing.place(1, 4)
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.tagged)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        #expect(try Self.header(editing).host.content.rows.first?.value == "Trip")
    }

    /// The match ends up selected in that block's source.
    @Test
    func findNextFromTheYAMLToARenderedBlockKeepsTheKeyboard() throws {
        let editing = Editing("---\ntitle: Home\n---\n\n[^1]: Trip note.\n\nBody.[^1]\n")
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        editing.list.engine.selectFound(try #require(editing.list.findMatches(of: "Trip").first))
        #expect(editing.focused === Self.view(editing, leaf: 1))
        #expect(editing.list.engine.selection == nil)
        try Self.expectSlotFitsHeader(editing)
    }

    @Test
    func findShowsTheYAMLOfAMatchInTheHeader() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        try Self.focusFindBar(editing)
        editing.list.engine.selectFound(Self.match("Trip", inLeaf: 0, editing))
        #expect(Self.view(editing, leaf: 0)?.string.hasPrefix("---\ntitle: Trip") == true)
        #expect(try Self.header(editing).host.isHidden)
    }

    /// ↑, Backspace, and ⌘↑ from the first line below the header leave the caret there.
    @Test
    func theCaretNeverGoesIntoTheHeader() {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        let start = DocumentPosition(index: 1, offset: 0)
        for selector in [#selector(NSResponder.moveUp(_:)), #selector(NSResponder.deleteBackward(_:))] {
            editing.place(1, 0)
            editing.press(selector)
            #expect(editing.caret == start)
        }
        editing.place(1, 4)
        editing.list.engine.moveToDocumentEdge(end: false)
        #expect(editing.caret == start)
        #expect(editing.markdown == Self.tagged)
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
    }

    /// A click on the header, or in the space above it, leaves a caret to type at: below it, its YAML unshown; and so
    /// does a double click, whose second press the header passes on to the canvas too.
    @Test(arguments: [false, true])
    func aClickOnTheHeaderGoesToTheBlockBelow(above: Bool) throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.place(1, 4)
        let header = try #require(Self.view(editing, leaf: 0)).frameInList
        let clickY = above ? header.minY / 2 : header.midY
        let point = editing.list.canvas.convert(NSPoint(x: header.minX + 4, y: clickY), to: nil)
        try editing.click(at: point)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        let frameView = try #require(editing.window.contentView?.superview)
        let target = try #require(frameView.hitTest(frameView.convert(point, from: nil)))
        let host = try #require(Self.header(editing).host as? FrontMatterHeaderHost)
        #expect(above || target.isDescendant(of: host))
        let second = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: editing.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 2, pressure: 1
        ))
        target.mouseDown(with: second)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        editing.type("x")
        #expect(editing.text(1) == "xBody text.")
    }

    @Test
    func typingElsewhereLeavesTheHeaderMeasured() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        let measures = editing.list.engine.counters.frontMatterMeasures
        try #require(measures > 0)
        editing.place(1, 0)
        editing.type("More ")
        #expect(editing.list.engine.counters.frontMatterMeasures == measures)
    }

    /// Prefetch would measure the header as its hidden view's one empty line.
    @Test
    func prefetchLeavesTheHeaderToTheMainActor() async throws {
        let markdown = Self.tagged + (0..<60).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let list = editing.list
        list.engine.scroll(toLeaf: 60)
        while let batch = list.engine.prefetch, !list.engine.isIdlePrefetch {
            await batch.value
        }
        try #require(list.engine.mounted[0] == nil && (1..<list.engine.index.count).allSatisfy(list.engine.index.isMeasured))
        list.engine.index.forgetMeasured(in: 0..<1)
        list.engine.prefetch?.cancel()
        list.engine.prefetch = nil
        list.engine.tileBlocks()
        let batch = try #require(list.engine.prefetch)
        await batch.value
        #expect(!list.engine.index.isMeasured(0))
    }

    @Test(arguments: [
        "---\n- a\n- b\n---\n\nBody.\n",
        "---\nabout: |\n" + String(repeating: "  x\n", count: 450) + "---\n\nBody.\n"
    ])
    func frontMatterTheHeaderCantShowStaysYAML(markdown: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        let view = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        #expect(!view.isHidden && view.rendered?.appearance == .panel)
        #expect(editing.list.engine.frontMatterHeader?.host.isHidden ?? true)
        #expect(editing.list.engine.takesCaret(0))
    }

    @Test
    func aReadOnlyHeaderOffersNoEditing() throws {
        let editing = Editing(Self.tagged)
        defer { editing.close() }
        editing.list.isEditable = false
        #expect(try !Self.header(editing).host.content.isEditable)
        editing.list.engine.editFrontMatterSource()
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
    }
}
