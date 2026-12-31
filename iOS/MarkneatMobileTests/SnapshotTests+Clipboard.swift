import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import MarkneatMobile

/// The canvas's Edit actions, through a pasteboard of the test's own.
extension SnapshotTests {
    @Test func anEditOverTheWordSelectPickedUndoesApartFromTyping() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n", caretAt: DocumentPosition(index: 0, offset: 3))
        let canvas = editor.view.canvas

        canvas.insertText(" two")
        canvas.select(nil)
        canvas.insertText("x")
        try #require(editor.markdown == "One x\n")
        canvas.undoManager?.undo()

        #expect(editor.markdown == "One two\n")
    }

    @Test func aSelectionAcrossBlocksCopiesCutsAndPastes() throws {
        let editor = try Editor()
        defer { editor.close() }
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        editor.view.pasteboard = pasteboard
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 1, offset: 2))
        )

        #expect(canvas.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        canvas.cut(nil)
        #expect(editor.markdown == "Oo\n")
        #expect(canvas.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        canvas.paste(nil)
        #expect(editor.markdown == "One\n\nTwo\n")
    }

    /// As a share sheet's Copy Link leaves it: a URL and no text.
    @Test func aLinkAloneOnTheClipboardPastesAsItsAddress() throws {
        let editor = try Editor()
        defer { editor.close() }
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        editor.view.pasteboard = pasteboard
        let address = "https://example.com/a?b=c%20d"
        pasteboard.itemProviders = [NSItemProvider(object: try #require(NSURL(string: address)))]
        #expect(!pasteboard.contains(pasteboardTypes: [UTType.utf8PlainText.identifier]))
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 3))
        let canvas = editor.view.canvas

        for action in [#selector(UIResponderStandardEditActions.paste(_:)), #selector(UIResponderStandardEditActions.pasteAndMatchStyle(_:))] {
            #expect(canvas.canPerformAction(action, withSender: nil))
        }
        canvas.paste(nil)
        #expect(editor.markdown == "One<\(address)>\n\nTwo\n")

        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 1, offset: 0)), to: Place(DocumentPosition(index: 1, offset: 3))
        )
        canvas.paste(nil)
        #expect(editor.markdown == "One<\(address)>\n\n[Two](\(address))\n")
    }

    /// `UIPasteboard.hasImages` is false for these.
    @Test(arguments: [(UTType.heic, "heic"), (.heif, "heif"), (.webP, "webp")])
    func anImageTypeUIKitDoesNotCountPastesAsItIs(type: UTType, pathExtension: String) throws {
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let image = Data([1, 2, 3])
        pasteboard.setData(image, forPasteboardType: type.identifier)
        #expect(pasteboard.holdsImages)
        #expect(pasteboard.images() == [.data(image, pathExtension: pathExtension)])
    }

    @Test(arguments: [UTType.gif, .tiff]) func anImageTypeNotKeptAsItIsPastesAsAPNG(type: UTType) throws {
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.cgImage)
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        pasteboard.setData(data as Data, forPasteboardType: type.identifier)

        #expect(pasteboard.holdsImages)
        guard case .data(let png, pathExtension: "png")? = pasteboard.images()?.first else {
            Issue.record("Pasted no PNG")
            return
        }
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    /// Safari's Copy puts the image before its address, and Firefox's puts them in no set order.
    @Test(arguments: [true, false]) func anImageCopiedWithItsAddressPastesAsTheImage(imageFirst: Bool) throws {
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let image = Data([1, 2, 3])
        let address = try #require(NSURL(string: "https://example.com/a"))
        let provider = NSItemProvider()
        if !imageFirst {
            provider.registerObject(address, visibility: .all)
        }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.webP.identifier, visibility: .all) { completion in
            completion(image, nil)
            return nil
        }
        if imageFirst {
            provider.registerObject(address, visibility: .all)
        }
        pasteboard.itemProviders = [provider]

        #expect(pasteboard.holdsImages)
        #expect(pasteboard.images() == [.data(image, pathExtension: "webp")])
        #expect(PasteboardReader.plainText(from: pasteboard) == "https://example.com/a")
    }

    /// As a share sheet copies an image shared with a link: an item each.
    @Test func anImageCopiedBeforeALinkPastesAsTheImage() throws {
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let contents = Data([1, 2, 3])
        let image = NSItemProvider(item: contents as NSData, typeIdentifier: UTType.heic.identifier)
        let link = try NSItemProvider(object: #require(NSURL(string: "https://example.com")))

        pasteboard.itemProviders = [image, link]
        #expect(!PasteboardReader.canRead(pasteboard))
        #expect(pasteboard.images() == [.data(contents, pathExtension: "heic")])

        pasteboard.itemProviders = [link, image]
        #expect(PasteboardReader.plainText(from: pasteboard) == "https://example.com")
        #expect(!pasteboard.holdsImages)
    }

    /// As an app copies a file: its contents and its address.
    @Test func aFilesAddressIsNoTextToPasteNorKeepsItsImageFromPasting() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let contents = Data([1, 2, 3])
        func copy(_ name: String) throws {
            let file = folder.appending(path: name)
            try contents.write(to: file)
            pasteboard.itemProviders = [try #require(NSItemProvider(contentsOf: file))]
            #expect(pasteboard.hasURLs)
        }

        try copy("a.zip")
        #expect(!PasteboardReader.canRead(pasteboard))
        #expect(!pasteboard.holdsImages)

        // Its neighbor's image, which nothing here reads, would offer a Paste that writes the file's address.
        pasteboard.itemProviders += [NSItemProvider(item: contents as NSData, typeIdentifier: UTType.png.identifier)]
        #expect(!pasteboard.holdsImages)

        try copy("a.heic")
        #expect(pasteboard.images() == [.data(contents, pathExtension: "heic")])
    }

    @Test func aReadOnlyNoteSelectsAndCopiesWithoutTyping() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.controller.contextMenuItems = EditorEditMenu.items
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        let range = try #require(canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 1, offset: 2))
        ))
        func formats() -> Bool {
            canvas.editMenu(for: range, suggestedActions: [])?.children.contains { $0.title == "Format" } == true
        }
        #expect(formats())

        editor.view.engine.isEditable = false
        try await poll { canvas.textInteraction.textInteractionMode == .nonEditable }
        canvas.selectedTextRange = range

        #expect(canvas.isFirstResponder)
        #expect(editor.view.window?.keyboardTakesTyping == false)
        #expect(canvas.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        #expect(!canvas.canPerformAction(#selector(UIResponderStandardEditActions.cut(_:)), withSender: nil))
        #expect(!formats())
        canvas.selectedTextRange = nil
        #expect(editor.view.engine.selection == nil)
        #expect(!canvas.isFirstResponder)
        #expect(!canvas.canPerformAction(#selector(UIResponderStandardEditActions.selectAll(_:)), withSender: nil))
        editor.view.giveKeyboardToCanvas()
        #expect(!canvas.isFirstResponder)

        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 0, offset: 2))
        )
        canvas.perform(.extend(.character(forward: false)))
        #expect(canvas.isFirstResponder)
        #expect(canvas.selectionDisplay?.isActivated == false)
        canvas.perform(.extend(.character(forward: false)))
        #expect(canvas.selectedTextRange.flatMap(canvas.text(in:)) == "O")
        #expect(canvas.selectionDisplay?.isActivated == true)
        canvas.perform(.moveDown)
        #expect(!canvas.isFirstResponder)

        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 0, offset: 2))
        )
        canvas.perform(.extend(.character(forward: false)))
        canvas.perform(.moveDown)
        #expect(!canvas.isFirstResponder)
    }

    @Test func theEditMenuHasTableAfterFormatInATableRowOnly() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.controller.contextMenuItems = EditorEditMenu.items
        editor.show("| A | B |\n| --- | --- |\n| 1 | 2 |\n\nAfter.\n", caretAt: DocumentPosition(index: 2, offset: 0))
        let canvas = editor.view.canvas
        let range = try #require(canvas.textRange(
            from: Place(DocumentPosition(index: 2, offset: 0)), to: Place(DocumentPosition(index: 2, offset: 1))
        ))
        func titles() -> [String] {
            canvas.editMenu(for: range, suggestedActions: [])?.children.map(\.title) ?? []
        }
        #expect(titles() == ["Format", "Table"])

        // Across rows, the canvas holds the selection, as the Mac's canvas menu has no Table.
        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 0)), to: Place(DocumentPosition(index: 2, offset: 1))
        )
        #expect(titles() == ["Format"])
        editor.view.engine.placeCaret(at: DocumentPosition(index: 3, offset: 0))
        #expect(titles() == ["Format"])
        editor.view.engine.placeCaret(at: DocumentPosition(index: 2, offset: 0))
        editor.view.engine.isEditable = false
        #expect(titles().isEmpty)
    }

    @Test func aNoteLockedMidEditSelectsThroughTheListAndShowsItOnceUnlocked() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        let word = try #require(canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 0)), to: Place(DocumentPosition(index: 0, offset: 3))
        ))

        editor.view.engine.isEditable = false
        try await poll { canvas.textInteraction.textInteractionMode == .nonEditable }
        _ = canvas.becomeFirstResponder()
        canvas.selectedTextRange = word
        #expect(canvas.selectedTextRange.flatMap(canvas.text(in:)) == "One")
        canvas.selectedTextRange = nil
        _ = canvas.becomeFirstResponder()
        #expect(canvas.selectedTextRange == nil)

        canvas.selectedTextRange = word
        editor.view.engine.isEditable = true
        try await poll { canvas.textInteraction.textInteractionMode == .editable }
        #expect(canvas.isFirstResponder)
        #expect(canvas.selectionDisplay?.isActivated == true)
    }
}
