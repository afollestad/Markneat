import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Insert ▸ Tags and Front Matter, and `/tags` and `/frontmatter`: the header's new tag or field input, which writes
/// nothing until it commits, above the first block when there's no front matter yet.
extension EditorWindowTests {
    nonisolated private static let plain = "Body text.\n\nMore.\n"

    private static func slash(_ word: String, _ editing: Editing) {
        for character in word {
            editing.type(String(character))
        }
        editing.press(#selector(NSResponder.insertNewline(_:)))
    }

    /// A click as AppKit sends it, at leaf `leaf`'s `offset` where the click found it: the pressed block's view takes the
    /// keyboard first, ending an input's editing, then gets the press.
    static func click(_ editing: Editing, _ leaf: Int, _ offset: Int, slip: CGFloat = 0) throws {
        let point = try editing.point(leaf, offset)
        let view = try #require(Self.view(editing, leaf: leaf))
        editing.window.makeFirstResponder(view)
        let now = try #require(editing.list.engine.item(of: view).map { editing.list.engine.index.leaf(ofItem: $0) })
        try editing.clickText(now, at: point, slip: slip)
    }

    /// The header stands above the first block, which keeps its place below it.
    private static func expectPendingHeader(_ editing: Editing, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let host = try Self.host(editing)
        let first = try #require(Self.view(editing, leaf: 0), sourceLocation: sourceLocation)
        #expect(!host.isHidden && host.content.isPending, sourceLocation: sourceLocation)
        #expect(host.frame.minY == editing.list.engine.columnGeometry().top && host.frame.height > 0, sourceLocation: sourceLocation)
        #expect(first.frame.minY > host.frame.maxY, sourceLocation: sourceLocation)
    }

    @Test
    func tagsFromTheSlashMenuWriteNothingUntilReturn() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.place(1, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        Self.slash("/tags", editing)
        let before = editing.markdown
        #expect(try Self.editingInput(editing) == .newTag)
        try Self.expectPendingHeader(editing)
        try Self.type("travel", into: .newTag, editing)
        #expect(editing.markdown == before)
        let top = try #require(Self.view(editing, leaf: 0)).frame.minY
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == "---\ntags: [travel]\n---\n\n" + before)
        // The header its commit makes stands as tall as the one it waited in.
        #expect(abs(try #require(Self.view(editing, leaf: 1)).frame.minY - top) < 0.01)
        #expect(try Self.editingInput(editing) == .newTag)
        #expect(try !Self.host(editing).content.isPending)
        Self.expectViewsMatchModel(editing)
        try Self.type("japan", into: .newTag, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown.hasPrefix("---\ntags: [travel, japan]\n---\n"))
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        // Back where `/tags` was typed, below the front matter it made.
        #expect(editing.caret == DocumentPosition(index: 3, offset: 0))
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == before)
        #expect(try Self.host(editing).isHidden)
    }

    /// Edit ▸ Undo from the pill a tag was just entered in, its typing gone with the commit, undoes the document's step.
    @Test
    func undoInTheOpenPillUndoesTheTagJustEntered() async throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.place(0, 0)
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        let action = #selector(FrontMatterHeaderHost.undo(_:))
        let responder = try #require(editing.window.firstResponder)
        let host = try #require(sequence(first: responder, next: \.nextResponder).first { $0.responds(to: action) } as? FrontMatterHeaderHost)
        let undo = NSMenuItem(title: "Undo", action: action, keyEquivalent: "")
        #expect(host.validateUserInterfaceItem(undo))
        #expect(undo.title == "Undo Add Tag")
        host.undo(nil)
        #expect(editing.markdown == Self.plain)
        Self.expectViewsMatchModel(editing)
        // The caret goes back where the step was made, the empty pill closing as it loses the keyboard.
        await Self.settle()
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
        #expect(host.isHidden)
        #expect(host.validateUserInterfaceItem(NSMenuItem(title: "Redo", action: #selector(FrontMatterHeaderHost.redo(_:)), keyEquivalent: "")))
        host.redo(nil)
        #expect(editing.markdown == "---\ntags: [travel]\n---\n\n" + Self.plain)
    }

    @Test(arguments: [false, true])
    func anEmptyPendingInputClosesWritingNothing(byLeaving: Bool) async throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.place(0, 4)
        let top = try #require(Self.view(editing, leaf: 0)).frame.minY
        editing.list.engine.insertBlock(.tags)
        try Self.expectPendingHeader(editing)
        if byLeaving {
            editing.place(1, 0)
            await Self.settle()
        } else {
            try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
            #expect(editing.caret == DocumentPosition(index: 0, offset: 4))
        }
        #expect(editing.markdown == Self.plain)
        #expect(try Self.host(editing).isHidden)
        #expect(try #require(Self.view(editing, leaf: 0)).frame.minY == top)
    }

    /// Clicking away from a pending tag adds it, the front matter it makes going above the clicked block.
    @Test(arguments: [false, true])
    func leavingAPendingTagMakesTheFrontMatter(byClick: Bool) async throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        if byClick {
            try Self.click(editing, 1, 2)
        } else {
            editing.place(1, 2)
        }
        await Self.settle()
        #expect(editing.markdown == "---\ntags: [travel]\n---\n\n" + Self.plain)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 2))
        #expect(try !Self.host(editing).content.addsTag)
        Self.expectViewsMatchModel(editing)
    }

    /// A drag from a click away from a pending tag selects in the block it started in, below the front matter it made.
    @Test
    func draggingAwayFromAPendingTagSelectsInTheClickedBlock() async throws {
        let editing = Editing("First para.\n\nSecond para.\n\nThird para.\n")
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        try Self.click(editing, 2, 0, slip: 30)
        await Self.settle()
        let selected = try #require(editing.focused?.selectedRange())
        #expect(editing.caret?.index == 3 && selected.location == 0 && selected.length > 0)
    }

    @Test(arguments: [FrontMatterInput.newTag, .newField, .newFieldValue])
    func aPendingInputReopensEmptyAfterEsc(input: FrontMatterInput) throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        let command: InsertCommand = input == .newTag ? .tags : .frontMatter
        editing.list.engine.insertBlock(command)
        try Self.type("travel", into: input, editing)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        editing.list.engine.insertBlock(command)
        #expect(try Self.host(editing).field(for: input)?.stringValue == "")
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.plain)
    }

    /// The field's row takes the place of its input's, so the text clicked stays under the pointer.
    @Test
    func clickingAwayFromAPendingFieldAddsItBelowTheClick() async throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.frontMatter)
        try Self.type("date", into: .newField, editing)
        let top = try #require(Self.view(editing, leaf: 1)).frame.minY
        try Self.click(editing, 1, 2)
        await Self.settle()
        #expect(editing.markdown == "---\ndate:\n---\n\n" + Self.plain)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 2))
        let after = try #require(Self.view(editing, leaf: 2)).frame.minY
        #expect(abs(after - top) < 0.01)
        #expect(try !Self.host(editing).content.addsField)
    }

    /// A selection dragged across blocks as the tag left commits stays, past the front matter the commit made.
    @Test
    func aSelectionDraggedAsAPendingTagLeftStays() async throws {
        let editing = Editing("First para.\n\nSecond para.\n\nThird.\n")
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        let (start, end) = (try editing.point(0, 2), try editing.point(1, 4))
        let first = try #require(Self.view(editing, leaf: 0))
        editing.window.makeFirstResponder(first)
        try editing.drag(from: start, through: [end])
        await Self.settle()
        #expect(editing.markdown.hasPrefix("---\ntags: [travel]\n---\n"))
        let selected = DocumentSelection(anchor: DocumentPosition(index: 1, offset: 2), focus: DocumentPosition(index: 2, offset: 4))
        #expect(editing.list.engine.selection == selected)
    }

    /// A press on a block's handle with a pending tag typed: run from the run loop, as the app's presses are, so the
    /// drag's own run serves the main queue, where the tag's commit waits for the press to end.
    @Test
    func aHandlePressAfterAPendingTagSelectsItsBlock() async throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        let point = try editing.point(1, 0)
        let event = { (type: NSEvent.EventType) throws -> NSEvent in
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: editing.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
        }
        let press = try event(.leftMouseDown)
        let release = try event(.leftMouseUp)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 0, 0, 0) { _ in
                MainActor.assumeIsolated {
                    // The canvas takes the keyboard as it's pressed, ending the tag's editing.
                    editing.window.makeFirstResponder(editing.list.canvas)
                    editing.list.dragEvents = { follow in
                        CFRunLoopRunInMode(CFRunLoopMode("NSEventTrackingRunLoopMode" as CFString), 0.05, false)
                        _ = follow(release)
                    }
                    editing.list.trackHandle(from: press, leaf: 1)
                    editing.list.dragEvents = nil
                    done.resume()
                }
            }
            CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
        }
        await Self.settle()
        #expect(editing.markdown == "---\ntags: [travel]\n---\n\n" + Self.plain)
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 2, focus: 2))
    }

    /// Edit YAML takes the keyboard from a new tag's or field's input, which commits first, before its YAML shows.
    @Test(arguments: [InsertCommand.tags, .frontMatter])
    func editYAMLCommitsANewInputFirst(command: InsertCommand) throws {
        let editing = Editing("---\ntitle: Trip\n---\n\nBody.\n")
        defer { editing.close() }
        editing.list.engine.insertBlock(command)
        let input: FrontMatterInput = command == .tags ? .newTag : .newField
        try Self.type("date", into: input, editing)
        editing.list.engine.editFrontMatterSource()
        #expect(editing.focused?.string == (command == .tags ? "---\ntitle: Trip\ntags: [date]\n---" : "---\ntitle: Trip\ndate:\n---"))
    }

    @Test
    func theNewTagsPillGrowsWithItsTag() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        let host = try Self.host(editing)
        let empty = try #require(host.field(for: .newTag)).frame.width
        try Self.type("photography-trips", into: .newTag, editing)
        #expect(try #require(host.field(for: .newTag)).frame.width > empty)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(try #require(host.field(for: .newTag)).frame.width == empty)
    }

    @Test
    func theNewTagsPillOpensAgainAtItsLeastWidth() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        let host = try Self.host(editing)
        let empty = try #require(host.field(for: .newTag)).frame.width
        try Self.type("photography-trips", into: .newTag, editing)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        editing.list.engine.insertBlock(.tags)
        #expect(try #require(host.field(for: .newTag)).frame.width == empty)
    }

    @Test
    func theNewTagsPillStaysInItsRow() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type(String(repeating: "long-tag-", count: 30), into: .newTag, editing)
        let host = try Self.host(editing)
        let field = try #require(host.field(for: .newTag))
        #expect(field.convert(field.bounds, to: host).maxX <= host.bounds.maxX)
    }

    @Test
    func theNewTagsPillFollowsTheTextSize() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type("photography-trips", into: .newTag, editing)
        let host = try Self.host(editing)
        let before = try #require(host.field(for: .newTag)).frame.width
        editing.list.setTheme(EditorTheme(textSize: 24, accent: Self.accent))
        #expect(try #require(host.field(for: .newTag)).frame.width > before)
    }

    /// A press on a block that takes no keyboard reaches the list with the pending tag still editing, which lands.
    @Test
    func clickingADividerAfterAPendingTagAddsIt() async throws {
        let editing = Editing("First.\n\n---\n\nLast.\n")
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        let divider = try #require(Self.view(editing, leaf: 1))
        let point = editing.list.canvas.convert(NSPoint(x: divider.frame.midX, y: divider.frame.midY), to: nil)
        try editing.clickText(1, at: point)
        await Self.settle()
        #expect(editing.markdown == "---\ntags: [travel]\n---\n\nFirst.\n\n---\n\nLast.\n")
        #expect(editing.window.firstResponder === editing.list.canvas)
    }

    /// The match was found in the text before the pending tag made the front matter, a block above it.
    @Test
    func findingAMatchWithAPendingTagTypedSelectsNothingStale() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        let match = (editing.markdown as NSString).range(of: "More")
        editing.list.engine.selectFound(match)
        #expect(editing.markdown == "---\ntags: [travel]\n---\n\n" + Self.plain)
        #expect(editing.list.engine.selection == nil && editing.caret == nil)
    }

    /// Opening a field from the tag's pill keeps the place the first command came from.
    @Test
    func aSecondCommandKeepsWhereTheFirstCameFrom() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.place(1, 3)
        editing.list.engine.insertBlock(.tags)
        try Self.type("travel", into: .newTag, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        editing.list.engine.insertBlock(.frontMatter)
        #expect(try Self.editingInput(editing) == .newField)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 3))
    }

    /// Front matter shown as its YAML to edit shows as the header again for a command's input.
    @Test
    func aCommandFromRevealedYAMLOpensTheHeader() throws {
        let editing = Editing("---\ntitle: Trip\n---\n\nBody.\n")
        defer { editing.close() }
        editing.list.engine.editFrontMatterSource()
        #expect(editing.list.engine.canInsertBlock(.tags))
        editing.list.engine.insertBlock(.tags)
        #expect(try Self.editingInput(editing) == .newTag)
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        // Back to the YAML's end, the tag added before it.
        try Self.type("trip", into: .newTag, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 28))
        #expect(editing.focused?.string == "---\ntitle: Trip\ntags: [trip]\n---")
    }

    @Test
    func frontMatterFromTheMenuNamesAFieldFirst() throws {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.place(1, 0)
        editing.list.engine.insertBlock(.frontMatter)
        #expect(try Self.editingInput(editing) == .newField)
        try Self.expectPendingHeader(editing)
        #expect(editing.markdown == Self.plain)
        try Self.type("date", into: .newField, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.plain)
        #expect(try Self.editingInput(editing) == .newFieldValue)
        try Self.type("today", into: .newFieldValue, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == "---\ndate: today\n---\n\n" + Self.plain)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
    }

    /// Scrolled far from the header, a command brings it into view for its input.
    @Test(arguments: [InsertCommand.tags, .frontMatter])
    func aCommandScrollsUpToTheHeader(command: InsertCommand) throws {
        let body = (1...80).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let editing = Editing("---\ntitle: Trip\n---\n\n\(body)\n")
        defer { editing.close() }
        editing.place(80, 0)
        #expect(editing.list.engine.mounted[0] == nil)
        editing.list.engine.insertBlock(command)
        let host = try Self.host(editing)
        #expect(try Self.editingInput(editing) == (command == .tags ? .newTag : .newField))
        #expect(!host.isHidden && editing.list.contentView.documentVisibleRect.intersects(host.frame))
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(editing.caret == DocumentPosition(index: 80, offset: 0))
    }

    @Test
    func frontMatterShownAsYAMLTakesTheCaretForAField() {
        let yaml = "---\n- one\n- two\n---\n\nBody.\n"
        let editing = Editing(yaml)
        defer { editing.close() }
        editing.place(1, 0)
        #expect(!editing.list.engine.canInsertBlock(.tags))
        #expect(editing.list.engine.canInsertBlock(.frontMatter))
        editing.list.engine.insertBlock(.frontMatter)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 15))
        #expect(editing.markdown == yaml)
    }

    @Test
    func aReadOnlyFileOffersNoFieldOrTag() {
        let editing = Editing(Self.plain)
        defer { editing.close() }
        editing.list.isEditable = false
        #expect(!editing.list.engine.canInsertBlock(.tags) && !editing.list.engine.canInsertBlock(.frontMatter))
    }

    @Test
    func theSlashMenuFindsFieldsAndTags() {
        #expect(SlashItem.insert(.frontMatter).matches("frontmatter"))
        #expect(SlashItem.insert(.tags).matches("tags"))
        #expect(SlashItem.all.contains(.insert(.tags)))
    }
}
