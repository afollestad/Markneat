import AppKit
import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// What VoiceOver hears as it reads the rendered document: what moved the caret, the lines a block on screen wraps onto,
/// links and images by name, and the headings rotor from the first heading.
extension EditorWindowTests {
    /// Keys tell VoiceOver what they moved the caret by, so it reads the line ↓ lands on rather than guessing a word;
    /// typing tells it of an edit, and anything else (the caret placed) of a jump.
    @Test
    func selectionChangesSayWhatMovedThem() throws {
        let editing = Editing("First line.\n\nSecond line.\n\nThird.\n")
        defer { editing.close() }
        let list = editing.list
        editing.place(0, 2)
        #expect(list.selectionNotices.last == .jump)
        let before = list.selectionNotices.count
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 1 && list.selectionNotices.count > before)
        #expect(list.selectionNotices.last == AccessibilityTextChange(kind: .move, direction: .next, granularity: .line))
        editing.press(#selector(NSResponder.moveWordLeftAndModifySelection(_:)))
        #expect(list.selectionNotices.last == AccessibilityTextChange(kind: .extend, direction: .previous, granularity: .word))
        editing.place(1, 0)
        editing.type("x")
        #expect(list.selectionNotices.last == .edit)
        // A composition is an edit, though its marked text is in no document yet.
        editing.place(1, 0)
        let placed = list.selectionNotices.count
        let nowhere = NSRange(location: NSNotFound, length: 0)
        editing.focused?.setMarkedText("k", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        #expect(list.selectionNotices.count > placed && list.selectionNotices.last == .edit)
        editing.focused?.unmarkText()
        // Over a selection across blocks, the canvas has the keyboard.
        list.engine.selection = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 1), focus: DocumentPosition(index: 2, offset: 1))
        list.canvas.doCommand(by: #selector(NSResponder.moveRight(_:)))
        #expect(list.engine.selection == nil && editing.caret == DocumentPosition(index: 2, offset: 1))
        #expect(list.selectionNotices.last == AccessibilityTextChange(kind: .move, direction: .next, granularity: .character))
        list.engine.selection = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 1), focus: DocumentPosition(index: 2, offset: 1))
        // Every notice as it's posted: typing over the selection takes it first, an edit too.
        var told: [AccessibilityTextChange] = []
        var seen = list.selectionNotices.count
        editing.controller.onSelectionChange = {
            if list.selectionNotices.count != seen {
                seen = list.selectionNotices.count
                told.append(list.selectionNotices.last)
            }
        }
        list.canvas.insertText("y")
        #expect(editing.text(0) == "Fyhird.")
        #expect(told.count > 1 && told.allSatisfy { $0 == .edit })
        editing.controller.onSelectionChange = nil
        // ⌘A comes from the Edit menu, not a key binding.
        list.canvas.selectAll(nil)
        #expect(list.selectionNotices.last == AccessibilityTextChange(kind: .extend, granularity: .all))
        #expect(list.accessibilityChange == nil)
    }

    /// A key that edits elsewhere but here only moves the selection, changing no text (Tab to a table's next cell, Delete
    /// stepping back into a code block it can't join), is told last as a jump: VoiceOver reads nothing for a notice that
    /// says edit, waiting for the value's notice, which never comes.
    @Test
    func editKeysThatOnlyMoveTellAJump() throws {
        let editing = Editing("| A | B |\n| --- | --- |\n| one | two |\n\n```\ncode\n```\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        let markdown = editing.markdown
        editing.place(2, 1)
        let before = list.selectionNotices.count
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.markdown == markdown && list.selectionNotices.count > before + 1)
        #expect(list.selectionNotices.last == .jump)
        let after = try #require(editing.document.leaves.indices.last)
        editing.place(after, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == markdown && editing.caret?.index != after)
        #expect(list.selectionNotices.last == .jump)
        // An edit that changed the text stays one.
        editing.place(after, 0)
        editing.press(#selector(NSResponder.deleteForward(_:)))
        #expect(editing.markdown != markdown && list.selectionNotices.last == .edit)
    }

    /// A block laid out reads by the lines it wraps onto, as a text view's do, a caret at a wrap on the line it shows on;
    /// the lines after it are numbered past its wraps, and every offset is on the line whose range holds it.
    @Test
    func aWrappedBlockReadsByItsLines() throws {
        let long = Array(repeating: "Words that wrap across the column", count: 8).joined(separator: " ") + "."
        let editing = Editing("# Title\n\n\(long)\n\nAfter.\n\n```\na\nb\n```\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        let wraps = Self.lineStarts(of: view)
        try #require(wraps.count > 2)
        let start = text.start(ofLeaf: 1)
        let first = canvas.accessibilityLine(for: start + 1)
        #expect(first == 1)
        let ends = wraps.dropFirst().map { start + $0 } + [start + text.text(ofLeaf: 1).utf16.count + 1]
        let lines = (0..<wraps.count).map { canvas.accessibilityRange(forLine: first + $0) }
        #expect(lines.map(\.location) == wraps.map { start + $0 })
        #expect(lines.map(NSMaxRange) == ends)
        #expect(canvas.accessibilityString(for: canvas.accessibilityRange(forLine: first + wraps.count)) == "After.\n")
        // Every line follows the one before, and holds the offsets that say they're on it.
        var lineOfOffset: [Int] = []
        var lineOfRange: [Int] = []
        var line = 0
        var next = 0
        while next < text.length {
            let range = canvas.accessibilityRange(forLine: line)
            #expect(range.location == next && range.length > 0)
            for offset in range.location..<NSMaxRange(range) {
                lineOfOffset.append(canvas.accessibilityLine(for: offset))
                lineOfRange.append(line)
            }
            next = NSMaxRange(range)
            line += 1
        }
        #expect(lineOfOffset == lineOfRange)
        // A caret at a wrap shows at the end of the line before it when it's upstream (⌘→ put it there).
        editing.place(1, wraps[1])
        #expect(editing.focused === view)
        view.setSelectedRange(NSRange(location: wraps[1], length: 0), affinity: .upstream, stillSelecting: false)
        #expect(canvas.accessibilityInsertionPointLineNumber() == first)
        view.setSelectedRange(NSRange(location: wraps[1], length: 0), affinity: .downstream, stillSelecting: false)
        #expect(canvas.accessibilityInsertionPointLineNumber() == first + 1)
    }

    /// A block's lines follow its layout: narrower, or in larger text shown afresh in the same view, it wraps more, and
    /// reads so.
    @Test
    func wrappedLinesFollowTheLayout() throws {
        let long = Array(repeating: "Words that wrap across the column", count: 8).joined(separator: " ") + "."
        let editing = Editing("# Title\n\n\(long)\n\nAfter.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        let start = DocumentText(editing.document).start(ofLeaf: 1)
        let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        let wraps = Self.lineStarts(of: view)
        func read() -> [Int] {
            (0..<Self.lineStarts(of: view).count).map { canvas.accessibilityRange(forLine: 1 + $0).location - start }
        }
        #expect(read() == wraps)
        // Marked text, in no document yet, pushes the words after it along.
        editing.place(1, 5)
        let marked = String(repeating: "x", count: 24)
        let nowhere = NSRange(location: NSNotFound, length: 0)
        editing.focused?.setMarkedText(marked, selectedRange: NSRange(location: 24, length: 0), replacementRange: nowhere)
        let pushed = Self.lineStarts(of: view).map { editing.list.engine.modelPosition(ofShown: DocumentPosition(index: 1, offset: $0)).offset }
        try #require(pushed != wraps)
        #expect(read() == pushed)
        editing.focused?.unmarkText()
        #expect(read() == Self.lineStarts(of: view))
        editing.window.setContentSize(NSSize(width: 360, height: 400))
        editing.window.layoutIfNeeded()
        editing.list.tile()
        try #require(Self.lineStarts(of: view).count > wraps.count && Self.view(editing, leaf: 1) === view)
        #expect(read() == Self.lineStarts(of: view))
        editing.window.setContentSize(NSSize(width: 520, height: 400))
        editing.window.layoutIfNeeded()
        editing.list.tile()
        editing.list.setTheme(EditorTheme(textSize: 20, accent: EditorWindowTests.accent))
        editing.list.tile()
        try #require(Self.lineStarts(of: view).count > wraps.count && Self.view(editing, leaf: 1) === view)
        #expect(read() == Self.lineStarts(of: view))
    }

    /// An image loading into a block's text lays it out anew, in the same view with the same text, and its lines read as
    /// they now wrap.
    @Test
    func wrappedLinesFollowAnImageLoadingIn() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let long = Array(repeating: "Words that wrap across the column", count: 6).joined(separator: " ")
        let editing = Editing("# Title\n\nSee ![a](a.png) \(long).\n\nAfter.\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        // Not there yet: it loads, fails, and shows as a placeholder.
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        try await waitUntil { loads.count == 1 }
        editing.list.engine.layOutLoadedImages()
        let canvas = editing.list.canvas
        let start = DocumentText(editing.document).start(ofLeaf: 1)
        let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        func read() -> [Int] {
            (0..<Self.lineStarts(of: view).count).map { canvas.accessibilityRange(forLine: 1 + $0).location - start }
        }
        let placeholder = Self.lineStarts(of: view)
        #expect(read() == placeholder)
        let decoded = try #require(ImageDecoder.decode(try Self.png(width: 400, height: 20)))
        store.finish(ImageReference.file(folder.url.appendingPathComponent("a.png").standardizedFileURL).key, decoded)
        try await waitUntil { loads.count == 2 }
        editing.list.engine.layOutLoadedImages()
        try #require(Self.lineStarts(of: view) != placeholder && Self.view(editing, leaf: 1) === view)
        #expect(read() == Self.lineStarts(of: view))
    }

    /// Where each line `view` lays its text out on starts.
    static func lineStarts(of view: TextBlockView) -> [Int] {
        guard let layoutManager = view.layoutManager else {
            return []
        }
        var starts: [Int] = []
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, _, _, glyphs, _ in
            starts.append(layoutManager.characterIndexForGlyph(at: glyphs.location))
        }
        return starts
    }

    /// A line break at a wrapped block's end starts an empty line, as it shows: the caret there reads it, not the line
    /// before.
    @Test
    func anEmptyLastLineReadsAsOne() throws {
        let long = Array(repeating: "Words that wrap across the column", count: 8).joined(separator: " ") + "."
        let editing = Editing("\(long)\n\nAfter.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        editing.place(0, long.utf16.count)
        editing.press(#selector(NSTextView.insertLineBreak(_:)))
        let line = canvas.accessibilityInsertionPointLineNumber()
        #expect(canvas.accessibilityString(for: canvas.accessibilityRange(forLine: line)) == "\n")
        #expect(canvas.accessibilityString(for: canvas.accessibilityRange(forLine: line - 1))?.hasSuffix("column.\u{2028}") == true)
        #expect(canvas.accessibilityString(for: canvas.accessibilityRange(forLine: line + 1)) == "After.\n")
    }

    /// A block not laid out (far below the screen) is a line of its own, as the model's lines are.
    @Test
    func aBlockNotLaidOutIsOneLine() throws {
        let long = Array(repeating: "Words that wrap across the column", count: 8).joined(separator: " ") + "."
        let filler = (0..<120).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let editing = Editing("\(filler)\n\n\(long)\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        let last = editing.document.leaves.count - 1
        #expect(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: last)] == nil)
        let line = canvas.accessibilityLine(for: text.start(ofLeaf: last) + 40)
        let whole = NSRange(location: text.start(ofLeaf: last), length: text.text(ofLeaf: last).utf16.count + 1)
        #expect(canvas.accessibilityRange(forLine: line) == whole)
    }

    /// A link or image reads as an element of its own that outlives the text VoiceOver fetched it with (and is the same one
    /// asked again), placed where it shows; pressing a link opens it.
    @Test
    func linksAndImagesStayReadable() throws {
        let editing = Editing("Read [the guide](https://example.com/guide) first.\n\n![A cat](cat.png)\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        let whole = NSRange(location: 0, length: text.length)
        weak var link: InlineAccessibilityElement?
        weak var image: InlineAccessibilityElement?
        autoreleasepool {
            let attributed = canvas.accessibilityAttributedString(for: whole)
            link = attributed?.attribute(.accessibilityLink, at: 6, effectiveRange: nil) as? InlineAccessibilityElement
            let shown = attributed?.attribute(.accessibilityAttachment, at: text.start(ofLeaf: 1), effectiveRange: nil)
            image = shown as? InlineAccessibilityElement
        }
        let kept = try #require(link)
        #expect(kept.accessibilityRole() == .link && kept.accessibilityLabel() == "the guide")
        #expect(kept.accessibilityURL()?.absoluteString == "https://example.com/guide")
        #expect(image?.accessibilityRole() == .image && image?.accessibilityLabel() == "A cat")
        let shown = canvas.accessibilityFrame(for: NSRange(location: 5, length: 9))
        #expect(!shown.isEmpty && kept.accessibilityFrame() == shown)
        let again = canvas.accessibilityAttributedString(for: whole)?.attribute(.accessibilityLink, at: 6, effectiveRange: nil)
        #expect(again as? InlineAccessibilityElement === kept)
        var opened: [String] = []
        editing.controller.onOpenLink = { opened.append($0) }
        #expect(kept.accessibilityPerformPress())
        #expect(opened == ["https://example.com/guide"])
    }

    /// VoiceOver starts the rotor's list from an item that names no element, and from the caret counts a heading that
    /// starts there as the next: the document's first heading is listed either way. Back from inside a heading finds it.
    @Test
    func theRotorListsTheFirstHeading() throws {
        let editing = Editing("# Trip\n\nIntro.\n\n## Packing\n\nList.\n")
        defer { editing.close() }
        let list = editing.list
        let text = DocumentText(editing.document)
        typealias Direction = NSAccessibilityCustomRotor.SearchDirection
        func step(from item: NSAccessibilityCustomRotor.ItemResult?, _ direction: Direction) -> NSAccessibilityCustomRotor.ItemResult? {
            let parameters = NSAccessibilityCustomRotor.SearchParameters()
            parameters.currentItem = item
            parameters.searchDirection = direction
            return list.rotor(list.headingsRotor, resultFor: parameters)
        }
        func place(_ offset: Int) -> NSAccessibilityCustomRotor.ItemResult {
            let item = NSAccessibilityCustomRotor.ItemResult(targetElement: list.canvas)
            item.targetRange = NSRange(location: offset, length: 0)
            return item
        }
        let start = NSAccessibilityCustomRotor.ItemResult(itemLoadingToken: "" as NSString, customLabel: "")
        start.targetRange = NSRange(location: 0, length: 0)
        let first = step(from: start, .next)
        #expect(first?.customLabel == "Trip")
        #expect(step(from: first, .next)?.customLabel == "Packing")
        #expect(step(from: place(0), .next)?.customLabel == "Trip")
        #expect(step(from: place(2), .next)?.customLabel == "Packing")
        let packing = text.start(ofLeaf: 2)
        #expect(step(from: place(packing + 3), .previous)?.customLabel == "Packing")
        #expect(step(from: place(packing), .previous)?.customLabel == "Trip")
        #expect(step(from: start, .previous)?.customLabel == "Packing")
        // A heading edited since it was found is still the one gone to.
        editing.place(0, 4)
        editing.type("s")
        #expect(step(from: first, .next)?.customLabel == "Packing")
    }

    /// An empty heading's result is passed going on, as any heading's is.
    @Test
    func theRotorStepsPastAnEmptyHeading() throws {
        let editing = Editing("# Trip\n\n#\n\n## Packing\n")
        defer { editing.close() }
        let list = editing.list
        var labels: [String] = []
        var item: NSAccessibilityCustomRotor.ItemResult?
        for _ in 0..<4 {
            let parameters = NSAccessibilityCustomRotor.SearchParameters()
            parameters.currentItem = item
            parameters.searchDirection = .next
            item = list.rotor(list.headingsRotor, resultFor: parameters)
            guard let found = item else {
                break
            }
            labels.append(found.customLabel ?? "?")
        }
        #expect(labels == ["Trip", "", "Packing"])
    }

    @Test
    func readingIsToldOfOnlyWithVoiceOverOn() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        let source = SourceEditorController()
        source.load(Self.accessibleMarkdown)
        let host = Self.host(source)
        defer { host.close() }
        let sourceView = try #require(source.textView)
        var isOn = false
        var reads = (rendered: 0, source: 0)
        editing.list.isVoiceOverOn = { isOn }
        sourceView.isVoiceOverOn = { isOn }
        try #require(editing.list.controller).onVoiceOverRead = { reads.rendered += 1 }
        source.onVoiceOverRead = { reads.source += 1 }
        let range = NSRange(location: 0, length: 4)
        for view in [editing.list.canvas, sourceView] as [NSView] {
            _ = view.accessibilityString(for: range)
        }
        #expect(reads == (0, 0), "Another app may ask with nobody reading")
        isOn = true
        for view in [editing.list.canvas, sourceView] as [NSView] {
            #expect(view.accessibilityString(for: range)?.isEmpty == false)
        }
        #expect(reads == (1, 1))
        for view in [editing.list.canvas, sourceView] as [NSView] {
            #expect(view.accessibilityAttributedString(for: range)?.length == 4)
        }
        #expect(reads == (2, 2))
    }
}
