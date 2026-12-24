import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
import MarkneatEditorCore
import MarkneatTestSupport

/// Format and Insert in source mode, through the view's actions as the menus send them.
extension EditorWindowTests {
    /// Each in its own undo group, as each key or menu choice is.
    @Test
    func sourceBoldIsOneUndoStepApartFromTyping() throws {
        let controller = SourceEditorController()
        controller.load("word here\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        let undo = try #require(view.undoManager)
        undo.groupsByEvent = false
        let step = { (action: () -> Void) in
            undo.beginUndoGrouping()
            action()
            undo.endUndoGrouping()
        }
        step { view.setSelectedRange(NSRange(location: 9, length: 0)); view.insertText("!", replacementRange: view.selectedRange()) }
        view.setSelectedRange(NSRange(location: 0, length: 4))
        step { view.formatInline(Self.item(EditorCommandTag.of(.bold))) }
        #expect(view.string == "**word** here!\n")
        #expect(view.selectedRange() == NSRange(location: 2, length: 4))
        #expect(undo.undoActionName == "Bold")
        step { view.setSelectedRange(NSRange(location: 14, length: 0)); view.insertText("?", replacementRange: view.selectedRange()) }
        undo.undo()
        #expect(view.string == "**word** here!\n")
        undo.undo()
        #expect(view.string == "word here!\n")
        undo.redo()
        #expect(view.string == "**word** here!\n")
        undo.undo()
        undo.undo()
        #expect(view.string == "word here\n")
    }

    @Test
    func sourceUndoMenuReachesTheViewsOwnHistory() throws {
        let controller = SourceEditorController()
        controller.load("word\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        let undo = try #require(view.undoManager)
        undo.groupsByEvent = false
        let undoItem = Self.item(0, action: #selector(SourceTextView.undo(_:)))
        let redoItem = Self.item(0, action: #selector(SourceTextView.redo(_:)))
        #expect(!view.validateUserInterfaceItem(undoItem))
        view.setSelectedRange(NSRange(location: 0, length: 4))
        undo.beginUndoGrouping()
        view.formatInline(Self.item(EditorCommandTag.of(.bold)))
        undo.endUndoGrouping()
        #expect(view.validateUserInterfaceItem(undoItem))
        #expect(undoItem.title == "Undo Bold")
        view.undo(undoItem)
        #expect(view.string == "word\n")
        #expect(view.validateUserInterfaceItem(redoItem))
        #expect(redoItem.title == "Redo Bold")
        view.redo(redoItem)
        #expect(view.string == "**word**\n")
    }

    @Test
    func sourceCommandsLandACompositionFirst() throws {
        let controller = SourceEditorController()
        controller.load("word \n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        var events: [String] = []
        controller.onComposingChange = { events.append("composing \($0)") }
        controller.onTextChange = { events.append("change") }
        view.setSelectedRange(NSRange(location: 5, length: 0))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.formatInline(Self.item(EditorCommandTag.of(.bold)))
        #expect(!controller.isComposing)
        #expect(view.string == "word か****\n")
        // The composition lands, as typed, before the command's own change.
        #expect(events.first == "composing true" && events.last == "change")
        #expect(events.dropLast().contains("composing false") && events.dropLast().contains("change"))
        #expect(view.selectedRange() == NSRange(location: 8, length: 0))
    }

    /// Inside a fence, in a file that can't change, and for the rendered view's own commands, the items find nothing to
    /// act on; a line too long to read as a menu opens says they would.
    @Test
    func sourceValidatesFormattingOnTheCaretsLine() throws {
        let long = String(repeating: "x", count: EditorLimits.validatedLength + 1)
        let controller = SourceEditorController()
        controller.load("Text\n\n```\ncode\nmore\n\(long)\nlast\n```\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        let bold = Self.item(EditorCommandTag.of(.bold), action: #selector(MarkdownFormattingActions.formatInline(_:)))
        #expect(view.validateUserInterfaceItem(bold))
        view.setSelectedRange(NSRange(location: 11, length: 0))
        #expect(!view.validateUserInterfaceItem(bold))
        view.setSelectedRange(NSRange(location: 21, length: 0))
        #expect(view.validateUserInterfaceItem(bold))
        // On the line after the long one, which only Move Up reads.
        view.setSelectedRange(NSRange(location: 22 + long.utf16.count, length: 0))
        #expect(!view.validateUserInterfaceItem(bold))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.isEditable = false
        #expect(!view.validateUserInterfaceItem(bold))
        #expect(!view.responds(to: #selector(MarkdownEditorActions.exitCodeBlock(_:))))
        #expect(!view.responds(to: #selector(MarkdownEditorActions.tableCommand(_:))))
        #expect(!view.responds(to: #selector(MarkdownEditorActions.selectBlock(_:))))
    }

    /// Quote reads the lines either side of the caret's, for a table; one too long to read says it would act.
    @Test
    func sourceValidatesQuoteWithinTheLinesAround() throws {
        let long = String(repeating: "x", count: EditorLimits.validatedLength + 1)
        let quote = Self.item(EditorCommandTag.of(BlockStyle.quote), action: #selector(MarkdownFormattingActions.applyBlockStyle(_:)))
        for (text, caret, expected) in [
            ("---\ntitle: x\nshort\n---\n", 5, false), ("---\ntitle: x\n\(long)\n---\n", 5, true),
            ("---\r\ntitle: x\r\n\(long)\r\n---\r\n", 6, true),
            ("| a |\n| b |\n", 7, false), ("| \(long) |\n| b |\n", long.utf16.count + 7, true)
        ] {
            let controller = SourceEditorController()
            controller.load(text)
            let host = Self.host(controller)
            defer { host.close() }
            let view = try #require(controller.textView)
            view.setSelectedRange(NSRange(location: caret, length: 0))
            #expect(view.validateUserInterfaceItem(quote) == expected)
        }
    }

    @Test
    func sourceValidatesListsWithTheLineBelow() throws {
        let long = String(repeating: "x", count: EditorLimits.validatedLength + 1)
        let bulleted = Self.item(EditorCommandTag.of(BlockStyle.bulletedList), action: #selector(MarkdownFormattingActions.applyBlockStyle(_:)))
        for (text, expected) in [("Intro\n| a |\n| - |\n", false), ("Intro\n| \(long) |\n| - |\n", true), ("Intro\nmore\n", true)] {
            let controller = SourceEditorController()
            controller.load(text)
            let host = Self.host(controller)
            defer { host.close() }
            let view = try #require(controller.textView)
            view.setSelectedRange(NSRange(location: 2, length: 0))
            #expect(view.validateUserInterfaceItem(bulleted) == expected)
        }
    }

    @Test
    func sourceContextMenuLeadsWithTheAppsItems() throws {
        let controller = SourceEditorController()
        controller.contextMenuItems = { [NSMenuItem(title: "Format", action: nil, keyEquivalent: "")] }
        controller.load("Some text.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        let items = try #require(view.menu(for: try Self.rightClick(atRightOf: 1, in: view))).items
        #expect(items.first?.title == "Format")
        #expect(items.count > 1 && items[1].isSeparatorItem)
        let again = try #require(view.menu(for: try Self.rightClick(atRightOf: 1, in: view))).items
        #expect(again.filter { $0.title == "Format" }.count == 1)
    }

    @Test
    func sourceInsertsChosenImagesBesideTheFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let controller = SourceEditorController()
        var imports = 0
        let changes = TextChanges()
        let copies = try TemporaryFolder()
        defer { copies.cleanUp() }
        controller.chooseImages = { ChosenImages(files: [shot], copies: copies.url) }
        controller.onImportingImages = { _ in imports += 1 }
        controller.onTextChange = { changes.count += 1 }
        controller.load("Before after.\n")
        let host = Self.host(controller, imageDirectory: folder.url)
        defer { host.close() }
        let view = try #require(controller.textView)
        let image = Self.item(EditorCommandTag.of(InsertCommand.image), action: #selector(MarkdownFormattingActions.insertBlock(_:)))
        view.setSelectedRange(NSRange(location: 7, length: 0))
        #expect(view.validateUserInterfaceItem(image))
        view.insertBlock(image)
        try await waitUntil { changes.count == 1 }
        #expect(view.string == "Before ![shot](shot.png)after.\n")
        #expect(imports == 1)
        #expect(await controller.imageImport?.value == true)
        #expect(!FileManager.default.fileExists(atPath: copies.url.path))
        #expect(view.undoManager?.undoActionName == "Insert Image")
        controller.chooseImages = nil
        #expect(!view.validateUserInterfaceItem(image))
    }

    /// Each waits for the one before, so they go in in the order they came.
    @Test
    func sourceImagesGoInInTheOrderTheyCame() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let first = elsewhere.url.appendingPathComponent("first.png")
        let second = folder.url.appendingPathComponent("second.png")
        try Self.png(width: 4, height: 4).write(to: first)
        try Self.png(width: 4, height: 4).write(to: second)
        let controller = SourceEditorController()
        controller.load("Before after.\n")
        let host = Self.host(controller, imageDirectory: folder.url)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 7, length: 0))
        let hold = HeldReads(of: first)
        defer { hold.stop() }
        let firstTask = try #require(view.insertImages([.file(first)]))
        // Beside the file already, it needs no copy: only waiting its turn keeps it after the first.
        let secondTask = try #require(view.insertImages([.file(second)]))
        try await waitUntil { hold.state.holding == 1 }
        hold.letGo()
        #expect(await secondTask.value)
        #expect(await firstTask.value)
        #expect(view.string == "Before ![first](assets/first.png)![second](second.png)after.\n")
    }

    @Test
    func sourceFootnotesNumberAfterTheFilesNotes() throws {
        let controller = SourceEditorController()
        controller.load("A[^3] b\n\n[^3]: Note.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 7, length: 0))
        view.insertBlock(Self.item(EditorCommandTag.of(InsertCommand.footnote)))
        #expect(view.string == "A[^3] b[^4]\n\n[^3]: Note.\n\n[^4]: ")
        #expect(view.selectedRange() == NSRange(location: (view.string as NSString).length, length: 0))
    }

    /// Its address selected, with nothing changed and Undo still naming what came before.
    @Test
    func sourceLinkAtACaretInALinkSelectsItsAddress() throws {
        let controller = SourceEditorController()
        controller.load("See [a](http://x) here\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 10, length: 0))
        view.editLink(nil)
        #expect(view.string == "See [a](http://x) here\n")
        #expect(view.selectedRange() == NSRange(location: 8, length: 8))
        #expect(view.undoManager?.canUndo == false)
    }

    /// Two insertions at one place (a fence's opener and closer around a triple-clicked blank line) undo as one.
    @Test
    func sourceInsertsAtOnePlaceUndoTogether() throws {
        let controller = SourceEditorController()
        controller.load("A\n\nB\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 2, length: 1))
        view.insertBlock(Self.item(EditorCommandTag.of(InsertCommand.codeBlock)))
        let inserted = view.string
        #expect(inserted.contains("```\n"))
        view.undoManager?.undo()
        #expect(view.string == "A\n\nB\n")
        view.undoManager?.redo()
        #expect(view.string == inserted)
    }

    @Test
    func sourceMovesLinesKeepingCRLF() throws {
        let controller = SourceEditorController()
        controller.load("a\r\nb\r\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.moveBlockDown(nil)
        #expect(view.string == "b\r\na\r\n")
        #expect(view.selectedRange() == NSRange(location: 3, length: 0))
        view.moveBlockDown(nil)
        #expect(view.string == "b\r\na\r\n")
    }

    static func item(_ tag: Int, action: Selector? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        item.tag = tag
        return item
    }
}

/// Changes the source view reported, observably.
@MainActor
@Observable
final class TextChanges {
    var count = 0
}
