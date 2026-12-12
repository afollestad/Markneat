import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// Front matter values over many lines: their inputs wrap and take line breaks, written as `|` blocks.
extension EditorWindowTests {
    enum LineBreakKey: CaseIterable, Sendable {
        case optionReturn
        case controlReturn
        case shiftReturn
    }

    private static func press(_ key: LineBreakKey, _ editing: Editing) throws {
        switch key {
        case .optionReturn:
            try press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), editing)
        case .controlReturn:
            try press(#selector(NSResponder.insertLineBreak(_:)), editing)
        case .shiftReturn:
            let field = try #require(try host(editing).editingField)
            let shift = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: editing.window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            )
            let currentEvent = field.currentEvent
            field.currentEvent = { shift }
            defer { field.currentEvent = currentEvent }
            try press(#selector(NSResponder.insertNewline(_:)), editing)
        }
    }

    private static func insert(_ text: String, _ editing: Editing) throws {
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    /// A body that scrolls on below the header in a 160-point window.
    nonisolated private static let longBody = fielded
        .replacingOccurrences(of: "Body text.", with: (1...40).map { "Paragraph \($0)." }.joined(separator: "\n\n"))

    /// A title of 15 lines, taller than a 160-point window.
    nonisolated private static let tall = longBody
        .replacingOccurrences(of: "title: Trip", with: "title: |\n  " + (1...15).map { "line \($0)" }.joined(separator: "\n  "))

    /// The line holding `location` in `editor`'s text, in the list's clip view, read through TextKit 2 as
    /// `BlockListView.caret(in:at:)` reads it.
    private static func line(at location: Int, in editor: NSTextView, _ editing: Editing) throws -> NSRect {
        let layout = try #require(editor.textLayoutManager)
        let place = try #require(layout.textContentManager?.location(layout.documentRange.location, offsetBy: location))
        return editor.convert(try #require(layout.textLayoutFragment(for: place)?.layoutFragmentFrame), to: editing.list.contentView)
    }

    @Test(arguments: LineBreakKey.allCases)
    func aLineBreakKeyBreaksAValueThatReturnWritesAsABlock(key: LineBreakKey) throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let title = try Self.valueInput(editing, "title")
        try Self.type("Trip", into: title, editing)
        try Self.press(key, editing)
        try Self.insert("to Porto", editing)
        #expect(try Self.editingInput(editing) == title)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "title: Trip", with: "title: |\n  Trip\n  to Porto"))
        #expect(try Self.editingInput(editing) == Self.valueInput(editing, "city"))
    }

    @Test
    func aPastedValueKeepsItsLinesButNoneAfterThem() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Trip\r\nto Porto\n\n", into: Self.valueInput(editing, "title"), editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "title: Trip", with: "title: |\n  Trip\n  to Porto"))
    }

    @Test
    func aNewFieldsValueOverManyLinesIsWrittenAsABlock() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAdding(.newField)
        try Self.insert("notes", editing)
        try Self.press(#selector(NSResponder.insertTab(_:)), editing)
        try Self.insert("One", editing)
        try Self.press(.optionReturn, editing)
        try Self.insert("Two", editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "city: Lisbon", with: "city: Lisbon\nnotes: |\n  One\n  Two"))
    }

    @Test
    func returnLeavesAValueEndingInALineBreakAsWritten() throws {
        let markdown = "---\ntitle: \"Trip\\n\"\n---\n\nBody.\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let title = try Self.valueInput(editing, "title")
        let field = try #require(try Self.host(editing).field(for: title))
        editing.window.makeFirstResponder(field)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == markdown)
    }

    @Test(arguments: [FrontMatterInput.newTag, .newField], [LineBreakKey.optionReturn, .controlReturn])
    func aNameOrATagTakesNoLineBreak(input: FrontMatterInput, key: LineBreakKey) throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAdding(input)
        try Self.insert("food", editing)
        try Self.press(key, editing)
        #expect(try Self.editingInput(editing) == input)
        #expect(try Self.host(editing).editingField?.currentEditor()?.string == "food")
    }

    @Test
    func shiftReturnInATagEntersItAsReturnDoes() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAdding(.newTag)
        try Self.insert("beach", editing)
        try Self.press(.shiftReturn, editing)
        #expect(editing.markdown.contains("tags: [lisbon, food, beach]"))
        #expect(try Self.editingInput(editing) == .newTag)
    }

    @Test
    func shiftTabInTheFirstValueKeepsWhatsTypedAndItsUndo() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto\n\n", into: Self.valueInput(editing, "title"), editing)
        try Self.press(#selector(NSResponder.insertBacktab(_:)), editing)
        await Self.settle()
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        #expect(editor.string == "Porto\n\n")
        editor.undoManager?.undo()
        #expect(editor.string == "Trip")
    }

    @Test
    func aValueGrowsAsItWrapsAndShrinksBackOnEsc() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let host = try Self.host(editing)
        let title = try Self.valueInput(editing, "title")
        let field = try #require(host.field(for: title))
        let (headerHeight, fieldHeight) = (host.frame.height, field.frame.height)
        let view = try #require(Self.view(editing, leaf: 0))
        let measures = editing.list.engine.counters.frontMatterMeasures
        try Self.type("Trips", into: title, editing)
        await Self.settle()
        #expect(editing.list.engine.counters.frontMatterMeasures == measures)
        try Self.type(String(repeating: "A long way to go. ", count: 30), into: title, editing)
        await Self.settle()
        host.layoutSubtreeIfNeeded()
        #expect(field.frame.height > fieldHeight * 2)
        #expect(host.frame.height - headerHeight == field.frame.height - fieldHeight)
        #expect(host.frame == view.frameInList)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        await Self.settle()
        host.layoutSubtreeIfNeeded()
        #expect(field.frame.height == fieldHeight)
        #expect(host.frame.height == headerHeight)
        #expect(host.frame == view.frameInList)
    }

    @Test(arguments: [false, true])
    func lineBreaksAfterAValueLeaveTheHeaderAsTallAsWhatItCommits(leaving: Bool) async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let host = try Self.host(editing)
        let headerHeight = host.frame.height
        try Self.type("Trips\n\n\n", into: Self.valueInput(editing, "title"), editing)
        await Self.settle()
        #expect(host.frame.height > headerHeight)
        if leaving {
            editing.window.makeFirstResponder(nil)
        } else {
            try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        }
        await Self.settle()
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "title: Trip", with: "title: Trips"))
        #expect(host.frame.height == headerHeight)
    }

    @Test
    func aClickInTheBodyLandsWhereItPressedAsAValuesTrailingLineBreaksDrop() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Trip\n\n", into: Self.valueInput(editing, "title"), editing)
        await Self.settle()
        try Self.click(editing, 1, 2)
        await Self.settle()
        #expect(editing.caret == DocumentPosition(index: 1, offset: 2))
    }

    @Test
    func aValueBackToOneLineAfterTheWindowNarrowedFitsTheHeaderAgain() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let host = try Self.host(editing)
        let field = try #require(host.field(for: Self.valueInput(editing, "title")))
        let (headerHeight, wide) = (host.frame.height, try #require(editing.window.contentView).frame.size)
        let resize = { (width: CGFloat) in
            editing.window.setContentSize(NSSize(width: width, height: wide.height))
            editing.window.layoutIfNeeded()
            editing.list.tile()
            host.layoutSubtreeIfNeeded()
        }
        resize(wide.width - 200)
        let narrow = field.bounds.width
        resize(wide.width)
        try #require(narrow < field.bounds.width)
        var words = "Trip"
        while field.fittingHeight(width: narrow) == field.fittingHeight(width: field.bounds.width) {
            words += " far"
            field.stringValue = words
        }
        field.stringValue = "Trip"
        try Self.type(words, into: Self.valueInput(editing, "title"), editing)
        await Self.settle()
        try #require(host.frame.height == headerHeight)
        resize(wide.width - 200)
        try #require(host.frame.height > headerHeight)
        try #require(editing.window.firstResponder as? NSTextView).selectAll(nil)
        try Self.insert("Trip", editing)
        await Self.settle()
        #expect(host.frame.height == headerHeight)
    }

    @Test
    func aValueGrowingPastTheViewKeepsItsCaretInView() async throws {
        let editing = Editing(Self.longBody, height: 160)
        defer { editing.close() }
        try Self.type("Trip", into: Self.valueInput(editing, "title"), editing)
        await Self.settle()
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        for line in 0..<15 {
            try Self.press(.optionReturn, editing)
            try Self.insert("line \(line)", editing)
            await Self.settle()
            #expect(try editing.list.contentView.bounds.contains(Self.line(at: editor.selectedRange().location - 1, in: editor, editing)))
        }
    }

    @Test
    func aSelectionInATallValueKeepsTheEndThatMovedInView() async throws {
        let editing = Editing(Self.tall, height: 160)
        defer { editing.close() }
        let clip = editing.list.contentView
        editing.window.makeFirstResponder(try Self.host(editing).field(for: Self.valueInput(editing, "title")))
        await Self.settle()
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        let end = (editor.string as NSString).length
        try Self.press(#selector(NSResponder.moveToEndOfDocument(_:)), editing)
        await Self.settle()
        #expect(try clip.bounds.contains(Self.line(at: end - 1, in: editor, editing)))
        #expect(try !clip.bounds.intersects(Self.line(at: 0, in: editor, editing)))
        for _ in 1..<15 {
            try Self.press(#selector(NSResponder.moveUpAndModifySelection(_:)), editing)
        }
        await Self.settle()
        #expect(try clip.bounds.contains(Self.line(at: 0, in: editor, editing)))
        try Self.press(#selector(NSResponder.moveToEndOfDocument(_:)), editing)
        await Self.settle()
        for _ in 1..<15 {
            try Self.press(#selector(NSResponder.moveUp(_:)), editing)
        }
        await Self.settle()
        #expect(try clip.bounds.contains(Self.line(at: editor.selectedRange().location, in: editor, editing)))
    }

    @Test(arguments: [false, true])
    func aTallValueTakingTheKeyboardShowsItsStartUnlessPressed(pressed: Bool) async throws {
        let editing = Editing(Self.tall, height: 160)
        defer { editing.close() }
        let clip = editing.list.contentView
        let field = try #require(try Self.host(editing).field(for: Self.valueInput(editing, "title")))
        Self.scroll(to: 120, editing)
        let shown = clip.bounds
        try #require(!shown.intersects(field.convert(NSRect(x: 0, y: 0, width: field.bounds.width, height: 1), to: clip)))
        let press = NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: editing.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )
        field.currentEvent = { pressed ? press : nil }
        editing.window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        await Self.settle()
        #expect(pressed ? clip.bounds == shown : try clip.bounds.contains(Self.line(at: 0, in: editor, editing)))
    }

    @Test
    func selectAllInATallValueHoldsTheView() async throws {
        let editing = Editing(Self.tall, height: 160)
        defer { editing.close() }
        let clip = editing.list.contentView
        editing.window.makeFirstResponder(try Self.host(editing).field(for: Self.valueInput(editing, "title")))
        await Self.settle()
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        // Taking the keyboard selected it all already; from a caret, Select All moves one end or both.
        for caret in [nil, 40, (editor.string as NSString).length] {
            if let caret {
                editor.setSelectedRange(NSRange(location: caret, length: 0))
                await Self.settle()
            }
            Self.scroll(to: 120, editing)
            editor.selectAll(nil)
            await Self.settle()
            #expect(clip.bounds.minY == 120)
        }
    }

    @Test
    func clearingATallValueKeepsItsInputInView() async throws {
        let editing = Editing(Self.tall, height: 160)
        defer { editing.close() }
        let field = try #require(try Self.host(editing).field(for: Self.valueInput(editing, "title")))
        editing.window.makeFirstResponder(field)
        try Self.press(#selector(NSResponder.moveToEndOfDocument(_:)), editing)
        await Self.settle()
        try Self.press(#selector(NSResponder.selectAll(_:)), editing)
        try Self.press(#selector(NSResponder.deleteBackward(_:)), editing)
        await Self.settle()
        #expect(editing.list.contentView.bounds.contains(field.convert(field.bounds, to: editing.list.contentView)))
    }
}
