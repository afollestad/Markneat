import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Images going to the view showing their file by the time they're chosen or copied, which may not be the one they were
/// asked for in: SwiftUI builds another as an iPad window crosses size classes.
extension EditorWindowTests {
    struct ImagePlace: Sendable, CustomTestStringConvertible {
        let name: String
        let markdown: String
        let start: DocumentPosition
        var end: DocumentPosition?
        let result: String

        var testDescription: String { name }
    }

    nonisolated static let imagePlaces = [
        ImagePlace(
            name: "At a caret",
            markdown: "Intro.\n\nAfter.\n", start: DocumentPosition(index: 1, offset: 0),
            result: "Intro.\n\n![shot](shot.png)After.\n"
        ),
        ImagePlace(
            name: "Over a selection",
            markdown: "Intro.\n\nAfter.\n", start: DocumentPosition(index: 1, offset: 0), end: DocumentPosition(index: 1, offset: 6),
            result: "Intro.\n\n![shot](shot.png)\n"
        ),
        // Selected across blocks, which a list built afresh doesn't select again: nothing's replaced.
        ImagePlace(
            name: "Over blocks",
            markdown: "Intro.\n\nAfter.\n", start: DocumentPosition(index: 0, offset: 5), end: DocumentPosition(index: 1, offset: 5),
            result: "Intro![shot](shot.png).\n\nAfter.\n"
        ),
        ImagePlace(
            name: "In a table cell",
            markdown: "| A | B |\n| --- | --- |\n| foo | bar |\n", start: DocumentPosition(index: 2, offset: 4),
            result: "| A | B |\n| --- | --- |\n| foo | ![shot](shot.png)bar |\n"
        ),
        ImagePlace(
            name: "Off screen",
            markdown: paragraphs(200), start: DocumentPosition(index: 150, offset: 0),
            result: paragraphs(200).replacingOccurrences(of: "Paragraph 150.", with: "![shot](shot.png)Paragraph 150.")
        )
    ]

    private nonisolated static func paragraphs(_ count: Int) -> String {
        (0..<count).map { "Paragraph \($0).\n" }.joined(separator: "\n")
    }

    @Test(arguments: imagePlaces)
    func imagesChosenGoWhereTheyWereAskedForInAListBuiltMeanwhile(place: ImagePlace) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing(place.markdown)
        defer { editing.close() }
        let rebuilt = Self.rebuilt(from: editing, in: folder)
        defer { rebuilt.close() }
        let panel = ImagePanel()
        let edits = EditCount()
        editing.controller.chooseImages = { await panel.choose() }
        editing.controller.onEdit = { edits.count += 1 }
        editing.place(place.start.index, place.start.offset)
        if let end = place.end {
            editing.list.engine.select(anchor: place.start, focus: end)
        }

        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        editing.controller.attach(rebuilt.list.engine)
        #expect(rebuilt.list.engine.pasteTarget(in: rebuilt.document) == nil)
        panel.answer([shot])
        try await waitUntil { edits.count == 1 }
        #expect(rebuilt.markdown == place.result)
        #expect(editing.markdown == place.markdown)
        #expect(rebuilt.list.engine.documentHasKeyboard)
    }

    @Test(arguments: imagePlaces)
    func imagesStillCopyingGoWhereTheyWereAskedForInAListBuiltMeanwhile(place: ImagePlace) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let editing = Editing(place.markdown)
        defer { editing.close() }
        let rebuilt = Self.rebuilt(from: editing, in: folder)
        defer { rebuilt.close() }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }
        editing.place(place.start.index, place.start.offset)
        if let end = place.end {
            editing.list.engine.select(anchor: place.start, focus: end)
        }

        let task = try #require(editing.list.engine.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        editing.controller.attach(rebuilt.list.engine)
        hold.letGo()
        #expect(await task.value)
        #expect(rebuilt.markdown == place.result.replacingOccurrences(of: "![shot](shot.png)", with: "![slow](assets/slow.png)"))
        #expect(editing.markdown == place.markdown)
        // The keyboard stays where it went.
        #expect(!rebuilt.list.engine.documentHasKeyboard)
    }

    /// One started in the new list waits its turn behind those started in the old one.
    @Test
    func imagesStillCopyingGoWhereTheCaretIsInAListBuiltMeanwhile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        let near = folder.url.appendingPathComponent("near.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        try Self.png(width: 4, height: 4).write(to: near)
        let editing = Editing("Intro.\n\nAfter.\n")
        defer { editing.close() }
        let rebuilt = Self.rebuilt(from: editing, in: folder)
        defer { rebuilt.close() }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        editing.place(1, 0)
        let first = try #require(editing.list.engine.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        editing.controller.attach(rebuilt.list.engine)
        rebuilt.place(0, 6)
        let second = try #require(rebuilt.list.engine.insert([.file(near)]))
        hold.letGo()
        let wentIn = (await first.value, await second.value)
        #expect(wentIn == (true, true))
        #expect(rebuilt.markdown == "Intro.![slow](assets/slow.png)![near](near.png)\n\nAfter.\n")
    }

    /// Where the person put it last, though its block's view has gone back to the pool.
    @Test
    func imagesStillCopyingGoWhereTheCaretWentOutOfSight() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let editing = Editing(Self.paragraphs(200))
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        editing.place(0, 0)
        let task = try #require(editing.list.engine.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        editing.place(2, 0)
        editing.window.makeFirstResponder(nil)
        editing.list.engine.scroll(toLeaf: 150)
        #expect(editing.list.engine.keyboardBlock == nil)
        hold.letGo()
        #expect(await task.value)
        #expect(editing.markdown.contains("Paragraph 1.\n\n![slow](assets/slow.png)Paragraph 2.\n"))
    }

    /// Typed before with the panel still open, which is a window of its own on the Mac.
    @Test
    func imagesChosenReplaceOnlyWhatWasSelectedForThem() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing("Say foo bar baz.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let panel = ImagePanel()
        let edits = EditCount()
        editing.controller.chooseImages = { await panel.choose() }
        editing.place(0, 0)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 7))

        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        editing.place(0, 0)
        editing.type("Well, ")
        editing.window.makeFirstResponder(nil)
        editing.controller.onEdit = { edits.count += 1 }
        panel.answer([shot])
        try await waitUntil { edits.count == 1 }
        #expect(editing.markdown == "Well, ![shot](shot.png)Say foo bar baz.\n")
    }

    /// `back`: the keyboard is with the note again before they're copied, as iOS gives it back once its picker is gone.
    @Test(arguments: [true, false])
    func imagesChosenReplaceBlocksSelectedWithTheKeyboardGone(back: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let editing = Editing("One.\n\nTwo.\n\nThree.\n\nFour.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let panel = ImagePanel()
        editing.controller.chooseImages = { await panel.choose() }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }
        editing.place(0, 2)
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 2, offset: 6))

        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        let responder = editing.window.firstResponder
        editing.window.makeFirstResponder(nil)
        panel.answer([slow])
        try await waitUntil { hold.state.holding == 1 }
        if back {
            editing.window.makeFirstResponder(responder)
        }
        hold.letGo()
        #expect(await editing.controller.imageImport?.value == true)
        #expect(editing.markdown == "One.\n\n![slow](assets/slow.png)\n\nFour.\n")

        editing.controller.undoManager.undo()
        #expect(editing.markdown == "One.\n\nTwo.\n\nThree.\n\nFour.\n")
        #expect(editing.list.engine.selection?.start == DocumentPosition(index: 1, offset: 0))
        #expect(editing.list.engine.selection?.end == DocumentPosition(index: 2, offset: 6))
    }

    @Test
    func imagesChosenGoAtTheCaretBeforeABlockWasSelectedWhole() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing("One.\n\nTwo.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let panel = ImagePanel()
        let edits = EditCount()
        editing.controller.chooseImages = { await panel.choose() }
        editing.controller.onEdit = { edits.count += 1 }
        editing.place(1, 2)

        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        editing.list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 1))
        panel.answer([shot])
        try await waitUntil { edits.count == 1 }
        #expect(editing.markdown == "One.\n\nTw![shot](shot.png)o.\n")
    }

    struct ImageFind: Sendable, CustomTestStringConvertible {
        let name: String
        var caret: Int?
        var match: NSRange?
        let result: String

        var testDescription: String { name }
    }

    @Test(arguments: [
        ImageFind(name: "No match", caret: 4, result: "Say ![shot](shot.png)foo bar.\n\n```\nfoo\n```\n"),
        ImageFind(
            name: "A match in code", caret: 4, match: NSRange(location: 13, length: 3),
            result: "Say ![shot](shot.png)foo bar.\n\n```\nfoo\n```\n"
        ),
        ImageFind(name: "No caret", match: NSRange(location: 4, length: 3), result: "Say foo![shot](shot.png) bar.\n\n```\nfoo\n```\n")
    ])
    func imagesChosenWithFindOpenLeaveItsMatchAndKeyboard(find: ImageFind) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing("Say foo bar.\n\n```\nfoo\n```\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let panel = ImagePanel()
        let edits = EditCount()
        editing.controller.chooseImages = { await panel.choose() }
        editing.controller.onEdit = { edits.count += 1 }
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        editing.window.contentView?.addSubview(field)
        func showFind() {
            #expect(editing.window.makeFirstResponder(field))
            find.match.map(editing.list.engine.selectFound)
        }
        if let caret = find.caret {
            editing.place(0, caret)
        } else {
            showFind()
        }

        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        showFind()
        panel.answer([shot])
        try await waitUntil { edits.count == 1 }
        #expect(editing.markdown == find.result)
        #expect(field.currentEditor() != nil)
    }

    struct EditedPlace: Sendable, CustomTestStringConvertible {
        let name: String
        let old: String
        let new: String
        /// The place in `old`, and in `new`.
        let place: Range<Int>
        let result: Range<Int>

        var testDescription: String { name }
    }

    @Test(arguments: [
        EditedPlace(name: "Typed before", old: "Say foo bar.", new: "Well, Say foo bar.", place: 4..<7, result: 10..<13),
        EditedPlace(name: "Typed after", old: "Say foo bar.", new: "Say foo bar baz.", place: 4..<7, result: 4..<7),
        EditedPlace(name: "Typed at a caret", old: "Say foo.", new: "Say x foo.", place: 4..<4, result: 6..<6),
        EditedPlace(name: "Typed before and after a caret", old: "Say foo bar", new: "Well, Say foo bar baz", place: 4..<4, result: 21..<21),
        EditedPlace(name: "Typed before and after a selection", old: "Say foo bar", new: "X Say foo bar baz", place: 4..<7, result: 17..<17),
        EditedPlace(name: "Changed inside a selection", old: "Say foo bar.", new: "Say fo bar.", place: 4..<7, result: 6..<6),
        // Several images put in at a caret leave the first alone in its block.
        EditedPlace(name: "Split at a caret", old: "Say foo.", new: "Say x", place: 4..<4, result: 5..<5),
        EditedPlace(name: "Shortened past it", old: "Say foo bar.", new: "Say", place: 8..<11, result: 3..<3),
        EditedPlace(name: "Blanks dropped on two lines", old: "One  \nsay foo  \nTwo", new: "One\nsay foo\nTwo", place: 10..<13, result: 8..<11)
    ])
    func aPlaceGoesThroughEdits(_ place: EditedPlace) {
        var document = MarkdownParser.parse(SourceBuffer("x\n"))
        document.replaceContent(at: 0, with: .inline(InlineContent(text: place.old)))
        var shown = document
        shown.replaceContent(at: 0, with: .inline(InlineContent(text: place.new)))
        func position(_ offset: Int) -> DocumentPosition {
            DocumentPosition(index: 0, offset: offset)
        }
        let range = InsertPlace((position(place.place.lowerBound), position(place.place.upperBound)), in: document).range(in: shown)
        #expect(range?.start == position(place.result.lowerBound))
        #expect(range?.end == position(place.result.upperBound))
    }

    /// Two pasted one after the other, at a caret or over a selection, the first in before the list is built afresh.
    @Test(arguments: [7, 4])
    func imagesStillCopyingGoAfterThoseBeforeThemInAListBuiltMeanwhile(from start: Int) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let files = ["a.png", "b.png"].map(elsewhere.url.appendingPathComponent)
        for file in files {
            try Self.png(width: 4, height: 4).write(to: file)
        }
        let editing = Editing("Say foo bar baz.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let holds = files.map { HeldReads(of: $0) }
        defer { holds.forEach { $0.stop() } }
        editing.place(0, start)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: start), focus: DocumentPosition(index: 0, offset: 7))

        let first = try #require(editing.list.engine.insert([.file(files[0])]))
        let second = try #require(editing.list.engine.insert([.file(files[1])]))
        try await waitUntil { holds[0].state.holding == 1 }
        holds[0].letGo()
        #expect(await first.value)
        try await waitUntil { holds[1].state.holding == 1 }
        let rebuilt = Self.rebuilt(from: editing, in: folder)
        defer { rebuilt.close() }
        editing.controller.attach(rebuilt.list.engine)
        holds[1].letGo()
        #expect(await second.value)
        let kept = start == 7 ? "foo" : ""
        #expect(rebuilt.markdown == "Say \(kept)![a](assets/a.png)![b](assets/b.png) bar baz.\n")
    }

    @Test
    func sourceImagesGoToTheViewShowingTheirFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        try Self.png(width: 4, height: 4).write(to: slow)
        let controller = SourceEditorController()
        let changes = TextChanges()
        let panel = ImagePanel()
        controller.chooseImages = { await panel.choose() }
        controller.onTextChange = { changes.count += 1 }
        controller.load("Before.\n\nAfter.\n")
        let host = Self.host(controller, imageDirectory: folder.url)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 9, length: 5))

        view.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        let second = Self.host(controller, imageDirectory: folder.url)
        defer { second.close() }
        let shown = try #require(controller.textView)
        #expect(shown !== view)
        panel.answer([shot])
        try await waitUntil { changes.count == 1 }
        #expect(shown.string == "Before.\n\n![shot](shot.png).\n")

        let hold = HeldReads(of: slow)
        defer { hold.stop() }
        let task = try #require(shown.insertImages([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        let third = Self.host(controller, imageDirectory: folder.url)
        defer { third.close() }
        let last = try #require(controller.textView)
        #expect(last !== shown)
        hold.letGo()
        #expect(await task.value)
        #expect(last.string == "Before.\n\n![shot](shot.png)![slow](assets/slow.png).\n")
    }

    /// A list built afresh for `editing`'s file, not showing it yet: as SwiftUI hands it over, with no caret.
    private static func rebuilt(from editing: Editing, in folder: TemporaryFolder) -> Editing {
        let rebuilt = Editing("")
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        rebuilt.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        rebuilt.list.setDocument(editing.document)
        return rebuilt
    }
}
