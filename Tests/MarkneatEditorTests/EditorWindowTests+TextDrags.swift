import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Text dropped into blocks, from the note itself and from other apps, and the caret a drag shows where it would land.
extension EditorWindowTests {
    /// A drag of what's selected in a note, and the note it leaves.
    nonisolated struct NoteDrag: CustomTestStringConvertible {
        let testDescription: String
        let markdown: String
        let source: (leaf: Int, range: NSRange)
        let target: (leaf: Int, offset: Int)
        var copying = false
        let result: String
    }

    private nonisolated static let table = "| One | Two |\n| --- | --- |\n| red | blue |\n"

    /// The note's own text goes with its styles, links, and images, each drop one undo step, and stays selected.
    @Test(arguments: [
        NoteDrag(
            testDescription: "later in its block", markdown: "Alpha **bravo** charlie.\n",
            source: (0, NSRange(location: 6, length: 6)), target: (0, 20), result: "Alpha charlie.**bravo**\n"
        ),
        NoteDrag(
            testDescription: "earlier in its block", markdown: "Alpha **bravo** charlie.\n",
            source: (0, NSRange(location: 6, length: 6)), target: (0, 0), result: "**bravo** Alpha charlie.\n"
        ),
        NoteDrag(
            testDescription: "copied in its block", markdown: "Alpha **bravo** charlie.\n",
            source: (0, NSRange(location: 6, length: 5)), target: (0, 0), copying: true, result: "**bravo**Alpha **bravo** charlie.\n"
        ),
        NoteDrag(
            testDescription: "to a later block", markdown: "One [link](https://example.com) two.\n\nThree.\n",
            source: (0, NSRange(location: 4, length: 5)), target: (1, 6), result: "One two.\n\nThree.[link](https://example.com)\n"
        ),
        NoteDrag(
            testDescription: "to an earlier block", markdown: "One.\n\nTwo *three* four.\n",
            source: (1, NSRange(location: 4, length: 5)), target: (0, 3), result: "One*three*.\n\nTwo  four.\n"
        ),
        NoteDrag(
            testDescription: "copied to another block", markdown: "One.\n\nTwo *three* four.\n",
            source: (1, NSRange(location: 4, length: 5)), target: (0, 3), copying: true, result: "One*three*.\n\nTwo *three* four.\n"
        ),
        NoteDrag(
            testDescription: "into a cell", markdown: "Some **bold** text.\n\n" + table,
            source: (0, NSRange(location: 5, length: 4)), target: (3, 3),
            result: "Some  text.\n\n| One | Two |\n| --- | --- |\n| red**bold** | blue |\n"
        ),
        NoteDrag(
            testDescription: "from cell to cell", markdown: table,
            source: (2, NSRange(location: 0, length: 3)), target: (2, 8), result: "| One | Two |\n| --- | --- |\n|  | bluered |\n"
        ),
        NoteDrag(
            testDescription: "out of a cell", markdown: table + "\nEnd.\n",
            source: (2, NSRange(location: 4, length: 4)), target: (3, 0), result: "| One | Two |\n| --- | --- |\n| red |  |\n\nblueEnd.\n"
        ),
        NoteDrag(
            testDescription: "into code, as text", markdown: "Some **bold** text.\n\n```\nlet a\n```\n",
            source: (0, NSRange(location: 5, length: 4)), target: (1, 4), result: "Some  text.\n\n```\nlet bolda\n```\n"
        ),
        NoteDrag(
            testDescription: "out of code, as text", markdown: "```\na *b* c\n```\n\nEnd.\n",
            source: (0, NSRange(location: 2, length: 3)), target: (1, 0), result: "```\na  c\n```\n\n\\*b\\*End.\n"
        ),
        NoteDrag(
            testDescription: "a line out of code", markdown: "```\none\ntwo\n```\n\nEnd.\n",
            source: (0, NSRange(location: 0, length: 4)), target: (1, 4), result: "```\ntwo\n```\n\nEnd.one\n"
        ),
        NoteDrag(
            testDescription: "within code", markdown: "```\none\ntwo\n```\n",
            source: (0, NSRange(location: 0, length: 4)), target: (0, 7), result: "```\ntwoone\n\n```\n"
        )
    ])
    func theNotesOwnTextIsDraggedInOneStep(_ drag: NoteDrag) throws {
        let editing = Editing(drag.markdown)
        defer { editing.close() }
        let source = try editing.block(drag.source.leaf), destination = try editing.block(drag.target.leaf)
        editing.place(drag.source.leaf, 0)
        source.setSelectedRange(drag.source.range)
        let dragged = (source.string as NSString).substring(with: drag.source.range)
            .trimmingCharacters(in: destination.isInline ? .newlines : [])

        let held = Drag(of: source, copying: drag.copying, at: editing.point(at: drag.target.offset, in: destination))
        #expect(editing.drop(held, on: destination) == (drag.copying ? .copy : .generic))
        #expect(editing.markdown == drag.result)
        #expect(editing.focused.map { ($0.string as NSString).substring(with: $0.selectedRange()) } == dragged)

        #expect(editing.controller.undoManager.undoActionName == "Drag")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == drag.markdown)
        #expect(!editing.controller.undoManager.canUndo)
        editing.controller.undoManager.redo()
        #expect(editing.markdown == drag.result)
    }

    /// Text dropped at either end of where it was already is moves nowhere, and leaves no undo step.
    @Test(arguments: [6, 11])
    func textMovedToWhereItIsChangesNothing(offset: Int) throws {
        let editing = Editing("Alpha bravo charlie.\n")
        defer { editing.close() }
        editing.place(0, 0)
        let block = try editing.block(0)
        block.setSelectedRange(NSRange(location: 6, length: 5))
        #expect(editing.drop(Drag(of: block, copying: false, at: editing.point(at: offset, in: block)), on: block) == [])
        #expect(editing.markdown == "Alpha bravo charlie.\n")
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// Text from another app goes in as Paste and Match Style puts it in, whatever fonts, links, and Markdown it brings, as
    /// a step of its own between typing before and after it.
    @Test
    func textFromAnotherAppGoesInPlain() throws {
        let editing = Editing("Start\n\n" + Self.table + "\n```\nlet a\n```\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.type("!")
        let rich = NSAttributedString(
            string: "a *b*", attributes: [.font: NSFont.boldSystemFont(ofSize: 30), .link: "https://example.com"]
        )
        let others = [
            NSPasteboard.PasteboardType.rtf: try #require(rich.rtf(from: NSRange(location: 0, length: rich.length))),
            .html: Data(#"<a href="https://example.com"><b>a *b*</b></a>"#.utf8)
        ]
        let block = try editing.block(0)
        #expect(editing.drop(Drag(of: "a *b*\n", beside: others, at: editing.point(at: 0, in: block)), on: block) == .copy)
        #expect(editing.markdown.hasPrefix("a \\*b\\*Start!\n"))
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 5))
        #expect(editing.controller.undoManager.undoActionName == "Drag")
        editing.focused?.setSelectedRange(NSRange(location: 5, length: 0))
        editing.type("?")
        editing.controller.undoManager.undo()
        #expect(editing.markdown.hasPrefix("a \\*b\\*Start!\n"))
        editing.controller.undoManager.undo()
        #expect(editing.markdown.hasPrefix("Start!\n"))

        let cell = try editing.block(3)
        #expect(editing.drop(Drag(of: "x\ny\n", beside: others, at: editing.point(at: 3, in: cell)), on: cell) == .copy)
        #expect(editing.markdown.contains("| redx<br>y | blue |"))
        editing.controller.undoManager.undo()
        #expect(editing.markdown.contains("| red | blue |"))

        let code = try editing.block(4)
        #expect(editing.drop(Drag(of: "*x*\n", beside: others, at: editing.point(at: 0, in: code)), on: code) == .copy)
        #expect(editing.markdown.hasSuffix("```\n*x*\nlet a\n```\n"))
    }

    /// Another note's text goes in as another app's does, and stays in that note.
    @Test
    func textFromAnotherNoteIsCopiedPlain() throws {
        let other = Editing("One **two**.\n")
        defer { other.close() }
        let editing = Editing("Three.\n")
        defer { editing.close() }
        other.place(0, 0)
        let source = try other.block(0), block = try editing.block(0)
        source.setSelectedRange(NSRange(location: 4, length: 3))
        editing.place(0, 0)
        #expect(editing.drop(Drag(of: source, copying: false, at: editing.point(at: 5, in: block)), on: block) == .copy)
        #expect(editing.markdown == "Threetwo.\n")
        #expect(other.markdown == "One **two**.\n")
    }

    /// A front matter value still being typed lands first, as a step of its own.
    @Test
    func aDropLeavesAValueBeingTypedItsOwnStep() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        try Self.type("Porto", into: Self.valueInput(editing, "title"), editing)
        let block = try editing.block(1)
        #expect(editing.drop(Drag(of: "x", at: editing.point(at: 0, in: block)), on: block) == .copy)
        let typed = Self.fielded.replacingOccurrences(of: "title: Trip", with: "title: Porto")
        #expect(editing.markdown == typed.replacingOccurrences(of: "Body", with: "xBody"))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == typed)
    }

    /// An image some browsers drag as HTML beside its address goes in as the image, as it pastes; code takes the address.
    @Test
    func aBrowsersImageGoesInAsTheImage() throws {
        let address = "https://example.com/star.png"
        let html = [NSPasteboard.PasteboardType.html: Data(#"<meta charset="utf-8"><img src="\#(address)" alt="Star">"#.utf8)]
        let markdown = "Before after.\n\n" + Self.table + "\n```\nlet a\n```\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        for (leaf, offset, result) in [
            (0, 7, "Before ![Star](\(address))after."), (3, 3, "| red![Star](\(address)) | blue |"), (4, 0, "\(address)let a")
        ] {
            let block = try editing.block(leaf)
            #expect(editing.drop(Drag(of: address, beside: html, at: editing.point(at: offset, in: block)), on: block) == .copy)
            #expect(editing.markdown.contains(result))
            editing.controller.undoManager.undo()
            #expect(editing.markdown == markdown)
        }

        // A link alone, with the same address as its text, is text.
        let link = [NSPasteboard.PasteboardType.html: Data(#"<a href="\#(address)">Star</a>"#.utf8)]
        let block = try editing.block(0)
        #expect(editing.drop(Drag(of: address, beside: link, at: editing.point(at: 7, in: block)), on: block) == .copy)
        #expect(!editing.markdown.contains("[Star]"))
    }

    @Test
    func aReadOnlyNoteTakesNoText() throws {
        let editing = Editing("One two.\n")
        defer { editing.close() }
        editing.list.isEditable = false
        let block = try editing.block(0)
        #expect(block.registeredDraggedTypes.isEmpty)
        #expect(editing.drop(Drag(of: "three", at: editing.point(at: 4, in: block)), on: block) == [])
        #expect(editing.markdown == "One two.\n")
    }

    /// A file that isn't an image is declined, though the address its app put beside it is text.
    @Test
    func aFileIsNotDroppedAsItsAddress() throws {
        let editing = Editing("One two.\n")
        defer { editing.close() }
        let block = try editing.block(0)
        let file = "file:///tmp/notes.pdf"
        let drag = Drag(of: file, beside: [.fileURL: Data(file.utf8)], at: editing.point(at: 4, in: block))
        #expect(editing.drop(drag, on: block) == [])
        #expect(editing.markdown == "One two.\n")
    }

    /// The composition lands first, which here closes a style, taking its marks out ahead of the drop.
    @Test
    func textDroppedDuringACompositionGoesWhereItWasLetGo() throws {
        let editing = Editing("Say then more.\n")
        defer { editing.close() }
        editing.place(0, 3)
        for character in " *so" {
            editing.type(String(character))
        }
        let block = try editing.block(0)
        block.setMarkedText("*", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editing.drop(Drag(of: "x", at: editing.point(at: 9, in: block)), on: block) == .copy)
        #expect(editing.markdown == "Say *so* xthen more.\n")
    }

    /// A drag of an image shows the caret where it would go in, as one of text does, until it leaves or is let go.
    @Test(arguments: [true, false])
    func aDragShowsWhereItWouldLand(isImage: Bool) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let block = try editing.block(0)
        let drag = isImage ? Drag(of: shot, at: editing.point(at: 7, in: block)) : Drag(of: "text", at: editing.point(at: 7, in: block))
        defer { drag.draggingPasteboard.releaseGlobally() }
        /// Where the caret shows, across the window.
        func caret() -> CGFloat? {
            block.subviews.first { $0 is NSTextInsertionIndicator && !$0.isHidden }.map { $0.convert($0.bounds, to: nil).midX }
        }

        #expect(caret() == nil)
        #expect(block.draggingEntered(drag) == .copy)
        #expect(abs(try #require(caret()) - drag.draggingLocation.x) < 2)
        drag.draggingLocation = editing.point(at: 2, in: block)
        #expect(block.draggingUpdated(drag) == .copy)
        #expect(abs(try #require(caret()) - drag.draggingLocation.x) < 2)
        block.draggingExited(drag)
        #expect(caret() == nil)

        #expect(block.draggingEntered(drag) == .copy)
        #expect(block.prepareForDragOperation(drag))
        #expect(block.performDragOperation(drag))
        block.concludeDragOperation(drag)
        #expect(caret() == nil)
    }
}
