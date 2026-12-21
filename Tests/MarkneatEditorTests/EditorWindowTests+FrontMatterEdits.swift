import AppKit
import MarkneatEditorCore
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Front matter edited in its header: values, tags and fields, each change one undo step.
extension EditorWindowTests {
    nonisolated static let fielded = "---\ntitle: Trip\ntags: [lisbon, food]\ncity: Lisbon\n---\n\nBody text.\n"

    static func host(_ editing: Editing) throws -> FrontMatterHeaderHost {
        try #require(editing.list.engine.frontMatterHeader?.host as? FrontMatterHeaderHost)
    }

    static func valueInput(_ editing: Editing, _ key: String) throws -> FrontMatterInput {
        let row = try #require(try host(editing).content.rows.first { $0.id.key == key })
        return .value(row.id)
    }

    /// Gives `input` the keyboard and types `text` over what it holds.
    static func type(_ text: String, into input: FrontMatterInput, _ editing: Editing) throws {
        let field = try #require(try host(editing).field(for: input))
        editing.window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    static func press(_ selector: Selector, _ editing: Editing) throws {
        try #require(editing.window.firstResponder as? NSTextView).doCommand(by: selector)
    }

    static func editingInput(_ editing: Editing) throws -> FrontMatterInput? {
        try host(editing).editingField?.input
    }

    /// Lets work the header put off to the next turn of the main queue run.
    static func settle() async {
        await withCheckedContinuation { done in
            DispatchQueue.main.async {
                done.resume()
            }
        }
    }

    @Test
    func returnCommitsAValueAndGoesToTheNextOne() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        #expect(editing.markdown == Self.fielded)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "title: Trip", with: "title: Porto"))
        #expect(try Self.editingInput(editing) == Self.valueInput(editing, "city"))
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.fielded)
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
    }

    @Test
    func escapeRevertsAValue() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let title = try Self.valueInput(editing, "title")
        try Self.type("Porto", into: title, editing)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(editing.markdown == Self.fielded)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(try Self.host(editing).field(for: title)?.stringValue == "Trip")
    }

    @Test
    func leavingAValueCommitsIt() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Lisboa", into: Self.valueInput(editing, "city"), editing)
        editing.place(1, 0)
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "city: Lisbon", with: "city: Lisboa"))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    @Test
    func tabStepsThroughTheInputs() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let title = try Self.valueInput(editing, "title")
        let city = try Self.valueInput(editing, "city")
        try Self.type("Trip", into: title, editing)
        try Self.press(#selector(NSResponder.insertBacktab(_:)), editing)
        #expect(try Self.editingInput(editing) == title)
        try Self.press(#selector(NSResponder.insertTab(_:)), editing)
        #expect(try Self.editingInput(editing) == city)
        try Self.press(#selector(NSResponder.insertBacktab(_:)), editing)
        #expect(try Self.editingInput(editing) == title)
        try Self.press(#selector(NSResponder.insertTab(_:)), editing)
        try Self.press(#selector(NSResponder.insertTab(_:)), editing)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(editing.markdown == Self.fielded)
    }

    @Test
    func removingATagOrAFieldIsOneUndoStep() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.removeFrontMatter(.removeTag("lisbon"), named: "Remove Tag")
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "[lisbon, food]", with: "[food]"))
        #expect(try Self.host(editing).content.tags == ["food"])
        let city = try #require(try Self.host(editing).content.rows.first { $0.id.key == "city" })
        editing.list.engine.removeFrontMatter(.removeField(city.id), named: "Remove Property")
        #expect(editing.markdown == "---\ntitle: Trip\ntags: [food]\n---\n\nBody text.\n")
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.fielded)
    }

    /// Removing the field being typed in takes the keyboard back to the note first: its input goes with it.
    @Test
    func removingTheFieldBeingEditedLeavesTheKeyboardInTheNote() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let city = try Self.valueInput(editing, "city")
        try Self.type("Lisboa", into: city, editing)
        guard case .value(let id) = city else {
            return
        }
        editing.list.engine.removeFrontMatter(.removeField(id), named: "Remove Property")
        #expect(editing.markdown == "---\ntitle: Trip\ntags: [lisbon, food]\n---\n\nBody text.\n")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.fielded)
    }

    /// A value being typed is saved with the document (a save, a file switch, quitting), its input keeping the keyboard.
    @Test
    func finishingCompositionsCommitsAValueBeingTyped() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let city = try Self.valueInput(editing, "city")
        try Self.type("Lisboa", into: city, editing)
        editing.controller.finishComposition()
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "city: Lisbon", with: "city: Lisboa"))
        #expect(try Self.editingInput(editing) == city)
        #expect(!editing.controller.isComposing)
        // Esc then goes back to what the file holds.
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        editor.insertText("x", replacementRange: editor.selectedRange())
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(try Self.host(editing).field(for: city)?.stringValue == "Lisboa")
        #expect(editing.markdown.contains("city: Lisboa\n"))
    }

    /// A value typed and not yet committed holds the file as a composition does: a change on disk makes a conflict
    /// rather than a reload that would drop it. A reload that comes anyway shows the file's value again.
    @Test
    func aValueBeingTypedCountsAsUncommitted() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        var reported: [Bool] = []
        editing.controller.onComposingChange = { reported.append($0) }
        let city = try Self.valueInput(editing, "city")
        try Self.type("Lisbon", into: city, editing)
        #expect(!editing.controller.isComposing)
        try Self.type("Lisboa", into: city, editing)
        #expect(editing.controller.isComposing)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer(Self.fielded)), keepingPlace: true)
        #expect(!editing.controller.isComposing)
        #expect(reported == [true, false])
        #expect(try Self.host(editing).field(for: city)?.stringValue == "Lisbon")
    }

    /// Undo and an input method's marked text change what an input holds too, past `controlTextDidChange`.
    @Test
    func undoAndMarkedTextInAValueCountAsWell() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let city = try Self.valueInput(editing, "city")
        try Self.type("Lisboa", into: city, editing)
        #expect(editing.controller.isComposing)
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        editor.undoManager?.undo()
        #expect(editor.string == "Lisbon")
        #expect(!editing.controller.isComposing)
        editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        #expect(editing.controller.isComposing)
    }

    /// The window going to the background lands a changed value, which would otherwise hold the file's saves.
    @Test
    func aChangedValueLandsAsTheWindowStopsBeingKey() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Lisboa", into: Self.valueInput(editing, "city"), editing)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: editing.window)
        #expect(editing.markdown.contains("city: Lisboa\n"))
        #expect(!editing.controller.isComposing)
    }

    /// A closing window takes the view down before the app's own commit reaches it.
    @Test
    func aValueBeingTypedLandsAsTheViewGoes() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Lisboa", into: Self.valueInput(editing, "city"), editing)
        editing.controller.detach(editing.list.engine)
        #expect(editing.markdown.contains("city: Lisboa\n"))
    }

    /// Out of its window first, the input has ended already, its commit put off to a turn that comes too late.
    @Test(arguments: [false, true])
    func aTypedTagLandsAsTheViewGoes(outOfItsWindow: Bool) throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterTag()
        try Self.type("beach", into: .newTag, editing)
        if outOfItsWindow {
            editing.list.removeFromSuperview()
        }
        editing.controller.detach(editing.list.engine)
        #expect(editing.markdown.contains("tags: [lisbon, food, beach]"))
    }

    @Test
    func aNewTagsPillStaysOpenForTheNext() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterTag()
        #expect(try Self.editingInput(editing) == .newTag)
        try Self.type("beach", into: .newTag, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown.contains("tags: [lisbon, food, beach]"))
        #expect(try Self.editingInput(editing) == .newTag)
        #expect(try Self.host(editing).field(for: .newTag)?.stringValue == "")
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(try !Self.host(editing).content.addsTag)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.fielded)
    }

    @Test
    func aNewTagThatsThereAlreadyBeeps() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterTag()
        try Self.type("Food", into: .newTag, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.fielded)
        #expect(try Self.editingInput(editing) == .newTag)
    }

    /// Leaving the new tag's pill adds what it holds on the next turn, as its field has finished editing.
    @Test
    func leavingANewTagAddsIt() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterTag()
        try Self.type("beach", into: .newTag, editing)
        editing.place(1, 0)
        await Self.settle()
        #expect(editing.markdown.contains("tags: [lisbon, food, beach]"))
        #expect(try !Self.host(editing).content.addsTag)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    @Test(arguments: [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:))])
    func aNewFieldsNameGoesOnToItsValueAndBothWriteOnce(key: Selector) throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterField()
        #expect(try Self.editingInput(editing) == .newField)
        try Self.type("date", into: .newField, editing)
        try Self.press(key, editing)
        #expect(editing.markdown == Self.fielded)
        #expect(try Self.editingInput(editing) == .newFieldValue)
        try Self.press(#selector(NSResponder.insertBacktab(_:)), editing)
        #expect(try Self.editingInput(editing) == .newField)
        try Self.press(key, editing)
        try Self.type("2026-12-07", into: .newFieldValue, editing)
        try Self.press(key, editing)
        #expect(editing.markdown.contains("city: Lisbon\ndate: 2026-12-07\n---"))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(try !Self.host(editing).content.addsField)
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.fielded)
    }

    /// Nothing of the row's own to undo yet: the document's last step stays, and so does the row.
    @Test
    func undoInANewFieldsRowKeepsIt() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.removeFrontMatter(.removeTag("food"), named: "Remove Tag")
        let removed = editing.markdown
        editing.list.engine.beginAddingFrontMatterField()
        try Self.type("date", into: .newField, editing)
        try Self.press(#selector(NSResponder.insertTab(_:)), editing)
        let host = try Self.host(editing)
        let item = NSMenuItem(title: "Undo Remove Tag", action: #selector(FrontMatterHeaderHost.undo(_:)), keyEquivalent: "")
        #expect(!host.validateUserInterfaceItem(item) && item.title == "Undo")
        host.undo(nil)
        #expect(editing.markdown == removed)
        #expect(try Self.editingInput(editing) == .newFieldValue)
        #expect(try Self.host(editing).field(for: .newField)?.stringValue == "date")
    }

    @Test
    func shiftTabFromANewFieldsNameAddsItAndGoesToTheRowAbove() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterField()
        try Self.type("date", into: .newField, editing)
        try Self.press(#selector(NSResponder.insertBacktab(_:)), editing)
        #expect(editing.markdown.contains("city: Lisbon\ndate:\n---"))
        #expect(try Self.editingInput(editing) == Self.valueInput(editing, "city"))
    }

    @Test(arguments: [false, true])
    func discardingANewFieldWritesNothing(pending: Bool) async throws {
        let markdown = pending ? "Body text.\n" : Self.fielded
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(pending ? 0 : 1, 2)
        editing.list.engine.insertBlock(.frontMatter)
        try Self.type("date", into: .newField, editing)
        try Self.type("today", into: .newFieldValue, editing)
        editing.list.engine.discardNewFrontMatterField()
        await Self.settle()
        #expect(editing.markdown == markdown)
        #expect(editing.list.engine.frontMatterHeader?.addsField == false)
        #expect(editing.caret == DocumentPosition(index: pending ? 0 : 1, offset: 2))
    }

    @Test
    func escInANewFieldsValueWritesNothing() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterField()
        try Self.type("date", into: .newField, editing)
        try Self.type("today", into: .newFieldValue, editing)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(editing.markdown == Self.fielded)
        #expect(try !Self.host(editing).content.addsField)
    }

    /// Clicking from the name into the value keeps the row; leaving the row adds both.
    @Test
    func leavingANewFieldsRowAddsItWithItsValue() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterField()
        try Self.type("date", into: .newField, editing)
        try Self.type("today", into: .newFieldValue, editing)
        await Self.settle()
        #expect(editing.markdown == Self.fielded)
        #expect(try Self.host(editing).content.addsField)
        editing.place(1, 0)
        await Self.settle()
        #expect(editing.markdown.contains("city: Lisbon\ndate: today\n---"))
        #expect(try !Self.host(editing).content.addsField)
    }

    /// A match found in the text before a value typed in the header commits would select the wrong text after it.
    @Test
    func findingAMatchCommitsAValueBeingTypedFirst() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let match = Self.match("Lisbon", inLeaf: 0, editing)
        try Self.type("Trip to Portugal", into: Self.valueInput(editing, "title"), editing)
        editing.list.engine.selectFound(match)
        #expect(editing.markdown.contains("title: Trip to Portugal\n"))
        #expect(editing.list.engine.selection == nil)
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        // One below the front matter keeps its place, and is selected straight away.
        let below = Self.match("text", inLeaf: 1, editing)
        try Self.type("Trip", into: Self.valueInput(editing, "title"), editing)
        editing.list.engine.selectFound(below)
        #expect(editing.markdown.contains("title: Trip\n"))
        #expect(editing.list.findClient.firstSelectedRange == Self.match("text", inLeaf: 1, editing))
    }

    /// Quick Open takes the keyboard from the new tag's input, which goes as it loses it: the view takes it back on Esc.
    @Test
    func theKeyboardComesBackToTheViewOnceANewTagsInputWent() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterTag()
        let field = try #require(try Self.host(editing).field(for: .newTag))
        editing.window.makeFirstResponder(nil)
        await Self.settle()
        #expect(field.window == nil)
        #expect(editing.controller.keyboardReturn(for: field) === editing.list.canvas)
    }

    /// A value committed with its header scrolled away (Return, a save, the window going to the background) leaves the
    /// header standing, its input with the keyboard.
    @Test(arguments: [false, true])
    func committingAValueScrolledAwayKeepsTheHeader(byReturn: Bool) throws {
        let markdown = Self.fielded + (0..<80).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        editing.list.engine.scroll(toLeaf: 70)
        editing.list.engine.tileBlocks()
        if byReturn {
            try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        } else {
            editing.controller.finishComposition()
        }
        #expect(editing.markdown.contains("title: Porto\n"))
        let host = try Self.host(editing)
        #expect(!host.isHidden && editing.list.engine.mounted[0] != nil)
        #expect(try Self.editingInput(editing) == (byReturn ? Self.valueInput(editing, "city") : Self.valueInput(editing, "title")))
    }

    /// A value's input stays while its header scrolls away hidden.
    @Test
    func theKeyboardComesBackToTheViewOnceAValuesHeaderScrolledAway() async throws {
        let markdown = Self.fielded + (0..<80).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        let field = try #require(try Self.host(editing).editingField)
        editing.list.engine.scroll(toLeaf: 70)
        editing.window.makeFirstResponder(nil)
        editing.list.engine.tileBlocks()
        await Self.settle()
        #expect(field.isHiddenOrHasHiddenAncestor)
        #expect(editing.controller.keyboardReturn(for: field) === editing.list.canvas)
    }

    @Test(arguments: [FrontMatterInput.newField, .newFieldValue], ["", "date"])
    func addFieldAgainKeepsTheRowsInput(input: FrontMatterInput, text: String) async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterField()
        try Self.type(text, into: input, editing)
        editing.list.engine.beginAddingFrontMatterField()
        await Self.settle()
        #expect(try Self.editingInput(editing) == input)
        #expect(editing.markdown == Self.fielded)
    }

    @Test(arguments: ["", "city"])
    func aNewFieldWithNoNameOrATakenOneWritesNothing(name: String) throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.beginAddingFrontMatterField()
        try Self.type(name, into: .newField, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        if !name.isEmpty {
            try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        }
        #expect(editing.markdown == Self.fielded)
        #expect(try Self.editingInput(editing) == (name.isEmpty ? nil : .newField))
    }

    @Test(arguments: [false, true])
    func aReloadOrReadOnlyDropsWhatsTyped(readOnly: Bool) throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        if readOnly {
            editing.list.isEditable = false
        } else {
            editing.list.setDocument(MarkdownParser.parse(SourceBuffer(Self.fielded)), keepingPlace: true)
        }
        #expect(editing.markdown == Self.fielded)
        #expect(editing.window.firstResponder === editing.list.canvas)
    }

    @Test
    func editYAMLKeepsWhatsTyped() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        editing.list.engine.editFrontMatterSource()
        #expect(editing.markdown.contains("title: Porto"))
        #expect(editing.caret?.index == 0)
        #expect(Self.view(editing, leaf: 0)?.isHidden == false)
    }

    @Test
    func theHeaderStaysMountedWhileAnInputHasTheKeyboard() throws {
        let markdown = Self.fielded + (0..<80).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        editing.list.engine.scroll(toLeaf: 80)
        #expect(editing.list.engine.mounted[0] != nil)
        #expect(try Self.editingInput(editing) == Self.valueInput(editing, "title"))
        #expect(editing.list.engine.documentHasKeyboard == false)
    }
}
