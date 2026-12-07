import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Front matter edited in its header: values, tags and fields, each change one undo step.
extension EditorWindowTests {
    nonisolated private static let fielded = "---\ntitle: Trip\ntags: [lisbon, food]\ncity: Lisbon\n---\n\nBody text.\n"

    private static func host(_ editing: Editing) throws -> FrontMatterHeaderHost {
        try #require(editing.list.frontMatterHeader?.host)
    }

    private static func valueInput(_ editing: Editing, _ key: String) throws -> FrontMatterInput {
        let row = try #require(try host(editing).content.rows.first { $0.id.key == key })
        return .value(row.id)
    }

    /// Gives `input` the keyboard and types `text` over what it holds.
    private static func type(_ text: String, into input: FrontMatterInput, _ editing: Editing) throws {
        let field = try #require(try host(editing).field(for: input))
        editing.window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    private static func press(_ selector: Selector, _ editing: Editing) throws {
        try #require(editing.window.firstResponder as? NSTextView).doCommand(by: selector)
    }

    private static func editingInput(_ editing: Editing) throws -> FrontMatterInput? {
        try host(editing).editingField?.input
    }

    /// Lets work the header put off to the next turn of the main queue run.
    private static func settle() async {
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
        editing.list.removeFrontMatter(.removeTag("lisbon"), named: "Remove Tag")
        #expect(editing.markdown == Self.fielded.replacingOccurrences(of: "[lisbon, food]", with: "[food]"))
        #expect(try Self.host(editing).content.tags == ["food"])
        let city = try #require(try Self.host(editing).content.rows.first { $0.id.key == "city" })
        editing.list.removeFrontMatter(.removeField(city.id), named: "Remove Field")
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
        editing.list.removeFrontMatter(.removeField(id), named: "Remove Field")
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
        editing.controller.detach(editing.list)
        #expect(editing.markdown.contains("city: Lisboa\n"))
    }

    /// Each input's typing undoes there only: the steps of one already left would replay its ranges over the next's text.
    @Test
    func typingLeftInAnotherInputCantBeUndoneHere() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(!editing.list.fieldsUndoManager.canUndo)
        try Self.type("Lisboa", into: Self.valueInput(editing, "city"), editing)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        #expect(!editing.list.fieldsUndoManager.canUndo)
    }

    @Test
    func aNewTagsPillStaysOpenForTheNext() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.beginAddingFrontMatterTag()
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
        editing.list.beginAddingFrontMatterTag()
        try Self.type("Food", into: .newTag, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.fielded)
        #expect(try Self.editingInput(editing) == .newTag)
    }

    /// Leaving the new tag's pill adds what it holds; it goes once its field has finished editing.
    @Test
    func leavingANewTagAddsIt() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.beginAddingFrontMatterTag()
        try Self.type("beach", into: .newTag, editing)
        editing.place(1, 0)
        #expect(editing.markdown.contains("tags: [lisbon, food, beach]"))
        await Self.settle()
        #expect(try !Self.host(editing).content.addsTag)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    @Test
    func aNewFieldsNameGoesOnToItsValue() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.beginAddingFrontMatterField()
        #expect(try Self.editingInput(editing) == .newField)
        try Self.type("date", into: .newField, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown.contains("city: Lisbon\ndate:\n---"))
        let date = try Self.valueInput(editing, "date")
        #expect(try Self.editingInput(editing) == date)
        try Self.type("2026-12-07", into: date, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown.contains("city: Lisbon\ndate: 2026-12-07\n---"))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// A match found in the text before a value typed in the header commits would select the wrong text after it.
    @Test
    func findingAMatchCommitsAValueBeingTypedFirst() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let match = Self.match("Lisbon", inLeaf: 0, editing)
        try Self.type("Trip to Portugal", into: Self.valueInput(editing, "title"), editing)
        editing.list.selectFound(match)
        #expect(editing.markdown.contains("title: Trip to Portugal\n"))
        #expect(editing.list.selection == nil)
        #expect(Self.view(editing, leaf: 0)?.isHidden == true)
        // One below the front matter keeps its place, and is selected straight away.
        let below = Self.match("text", inLeaf: 1, editing)
        try Self.type("Trip", into: Self.valueInput(editing, "title"), editing)
        editing.list.selectFound(below)
        #expect(editing.markdown.contains("title: Trip\n"))
        #expect(editing.list.findClient.firstSelectedRange == Self.match("text", inLeaf: 1, editing))
    }

    /// Quick Open takes the keyboard from the new tag's input, which goes as it loses it: the view takes it back on Esc.
    @Test
    func theKeyboardComesBackToTheViewOnceANewTagsInputWent() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.beginAddingFrontMatterTag()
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
        editing.list.scroll(toLeaf: 70)
        editing.list.tileBlocks()
        if byReturn {
            try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        } else {
            editing.controller.finishComposition()
        }
        #expect(editing.markdown.contains("title: Porto\n"))
        let host = try Self.host(editing)
        #expect(!host.isHidden && editing.list.mounted[0] != nil)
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
        editing.list.scroll(toLeaf: 70)
        editing.window.makeFirstResponder(nil)
        editing.list.tileBlocks()
        await Self.settle()
        #expect(field.isHiddenOrHasHiddenAncestor)
        #expect(editing.controller.keyboardReturn(for: field) === editing.list.canvas)
    }

    /// Add Field again, its name's input still open, leaves the keyboard there.
    @Test(arguments: ["", "date"])
    func addFieldAgainKeepsTheNamesInput(name: String) async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.beginAddingFrontMatterField()
        try Self.type(name, into: .newField, editing)
        editing.list.beginAddingFrontMatterField()
        await Self.settle()
        #expect(try Self.editingInput(editing) == .newField)
        #expect(editing.markdown == Self.fielded)
    }

    @Test(arguments: ["", "city"])
    func aNewFieldWithNoNameOrATakenOneWritesNothing(name: String) throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.beginAddingFrontMatterField()
        try Self.type(name, into: .newField, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        #expect(editing.markdown == Self.fielded)
        #expect(try Self.editingInput(editing) == (name.isEmpty ? nil : .newField))
    }

    @Test
    func typingInAnInputUndoesThere() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        let editor = try #require(editing.window.firstResponder as? NSTextView)
        #expect(editor.undoManager === editing.list.fieldsUndoManager)
        // Edit ▸ Undo goes to the first responder up the chain that takes it: the canvas would undo the document.
        let undo = #selector(FrontMatterHeaderHost.undo(_:))
        let target = sequence(first: editor as NSResponder, next: \.nextResponder).first { $0.responds(to: undo) }
        #expect(try target === Self.host(editing))
        // Validated there too, not left enabled under the document's step's name.
        let validated = try #require(target as? NSUserInterfaceValidations)
        #expect(!validated.validateUserInterfaceItem(UndoItem(action: #selector(FrontMatterHeaderHost.redo(_:)))))
        editing.list.removeFrontMatter(.removeTag("food"), named: "Remove Tag")
        let item = NSMenuItem(title: "Undo Remove Tag", action: undo, keyEquivalent: "")
        #expect(validated.validateUserInterfaceItem(item) == editing.list.fieldsUndoManager.canUndo)
        #expect(item.title == editing.list.fieldsUndoManager.undoMenuItemTitle)
        // VoiceOver doesn't take the canvas for the document's focus while the input has the keyboard.
        #expect(!editing.list.canvas.isAccessibilityFocused())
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
        editing.list.editFrontMatterSource()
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
        editing.list.scroll(toLeaf: 80)
        #expect(editing.list.mounted[0] != nil)
        #expect(try Self.editingInput(editing) == Self.valueInput(editing, "title"))
        #expect(editing.list.documentHasKeyboard == false)
    }
}

private final class UndoItem: NSObject, NSValidatedUserInterfaceItem {
    let action: Selector?
    let tag = 0

    init(action: Selector) {
        self.action = action
    }
}
