import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// ⌘Z and ⇧⌘Z from the front matter header's inputs: their own typing first, then the document's steps.
extension EditorWindowTests {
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
        editing.list.engine.removeFrontMatter(.removeTag("food"), named: "Remove Tag")
        let item = NSMenuItem(title: "Undo Remove Tag", action: undo, keyEquivalent: "")
        #expect(validated.validateUserInterfaceItem(item) == editing.list.fieldsUndoManager.canUndo)
        #expect(item.title == editing.list.fieldsUndoManager.undoMenuItemTitle)
        // VoiceOver doesn't take the canvas for the document's focus while the input has the keyboard.
        #expect(!editing.list.canvas.isAccessibilityFocused())
    }

    /// Undone from the field it changed, back in it with nothing typed: the step's value stays, its old text not
    /// committed over it as the step takes the keyboard.
    @Test(arguments: [false, true])
    func undoingAFieldsChangeFromItsInputPutsItBack(redoing: Bool) async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let title = try Self.valueInput(editing, "title")
        try Self.type("Porto", into: title, editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        let changed = editing.markdown
        let host = try Self.host(editing)
        if redoing {
            try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
            editing.controller.undoManager.undo()
        }
        let field = try #require(host.field(for: title))
        editing.window.makeFirstResponder(field)
        if redoing {
            host.redo(nil)
        } else {
            host.undo(nil)
        }
        await Self.settle()
        #expect(editing.markdown == (redoing ? changed : Self.fielded))
        #expect(redoing ? editing.controller.undoManager.canUndo : editing.controller.undoManager.canRedo)
    }

    @Test
    func redoKeepsWhatsTypedOverAnUndoneChange() async throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        try Self.press(#selector(NSResponder.insertNewline(_:)), editing)
        try Self.press(#selector(NSResponder.cancelOperation(_:)), editing)
        editing.controller.undoManager.undo()
        try Self.type("Faro", into: Self.valueInput(editing, "city"), editing)
        let host = try Self.host(editing)
        #expect(!host.validateUserInterfaceItem(NSMenuItem(title: "Redo", action: #selector(FrontMatterHeaderHost.redo(_:)), keyEquivalent: "")))

        host.redo(nil)
        await Self.settle()
        #expect(editing.markdown == Self.fielded)
        #expect(try Self.editingInput(editing) == Self.valueInput(editing, "city"))
        #expect((try Self.host(editing).field(for: Self.valueInput(editing, "city")))?.stringValue == "Faro")
    }
}

private final class UndoItem: NSObject, NSValidatedUserInterfaceItem {
    let action: Selector?
    let tag = 0

    init(action: Selector) {
        self.action = action
    }
}
