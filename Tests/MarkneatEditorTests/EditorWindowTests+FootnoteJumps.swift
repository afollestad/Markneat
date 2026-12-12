import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Going between a footnote's markers and its note: ⌘-click on a marker, a click on a rendered note's link back, and
/// VoiceOver pressing a marker or a note's opening.
extension EditorWindowTests {
    private static let filler = (0..<40).map { "Paragraph \($0) of the document." }.joined(separator: "\n\n")

    /// A ⌘-click, in the window, on the character at `offset` of leaf `leaf`'s view.
    private func commandClick(_ editing: Editing, leaf: Int, at offset: Int) throws {
        let view = try #require(Self.view(editing, leaf: leaf))
        let rect = editing.list.engine.caretRect(in: view, at: offset)
        try commandClick(editing, leaf: leaf, at: editing.list.canvas.convert(NSPoint(x: rect.minX + 2, y: rect.midY), to: nil))
    }

    /// A ⌘-click at `point`, in the window, on leaf `leaf`'s view.
    private func commandClick(_ editing: Editing, leaf: Int, at point: NSPoint) throws {
        let view = try #require(Self.view(editing, leaf: leaf))
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: .command, timestamp: 0, windowNumber: editing.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        view.mouseDown(with: event)
    }

    /// A click on the link back of the note leaf `leaf` shows rendered.
    private func clickBacklink(_ editing: Editing, leaf: Int) throws {
        try editing.clickText(leaf, at: try backlinkPoint(editing, leaf: leaf))
    }

    /// The middle of the link back of the note leaf `leaf` shows rendered, in the window.
    private func backlinkPoint(_ editing: Editing, leaf: Int) throws -> NSPoint {
        let view = try #require(Self.view(editing, leaf: leaf))
        let arrow = (view.string as NSString).range(of: "\u{21A9}\u{FE0E}", options: .backwards)
        try #require(arrow.location != NSNotFound)
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        let rect = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: arrow, actualCharacterRange: nil), in: container)
        let point = NSPoint(x: rect.midX + view.textContainerOrigin.x, y: rect.midY + view.textContainerOrigin.y)
        return view.convert(point, to: nil)
    }

    /// Whether leaf `leaf`'s block is mounted and on screen.
    private func isShown(_ editing: Editing, leaf: Int) -> Bool {
        Self.view(editing, leaf: leaf).map { $0.frameInList.intersects(editing.list.contentView.bounds) } ?? false
    }

    /// ⌘-click on a marker scrolls to its note and selects it whole, still rendered, in a read-only file too.
    @Test(arguments: [true, false])
    func commandClickOnAMarkerShowsItsNote(editable: Bool) throws {
        let editing = Editing("See[^Note] here.\n\n\(Self.filler)\n\n[^note]: The note.\n")
        defer { editing.close() }
        editing.list.isEditable = editable
        let note = editing.document.leaves.count - 1
        #expect(!isShown(editing, leaf: note))
        try commandClick(editing, leaf: 0, at: 3)
        #expect(isShown(editing, leaf: note))
        #expect(editing.list.engine.showsRendered(editing.document.leaves[note]))
        let end = DocumentPosition(index: note, offset: editing.list.engine.length(ofLeaf: note))
        #expect(editing.list.engine.selection == DocumentSelection(anchor: DocumentPosition(index: note, offset: 0), focus: end))
        #expect(editing.window.firstResponder === editing.list.canvas)
    }

    /// A click on a rendered note's link back scrolls to the first marker naming the note and puts the caret after it,
    /// in a table's row as in a paragraph; elsewhere on the note, a click shows its source.
    @Test(arguments: [
        ("First[^1] and again[^1].", 0, 6),
        ("| a | b[^1] |\n| - | - |", 0, 4)
    ])
    func aClickOnANotesLinkBackGoesToItsFirstMarker(_ naming: String, leaf: Int, offset: Int) throws {
        let editing = Editing("\(naming)\n\n\(Self.filler)\n\n[^1]: The note.\n")
        defer { editing.close() }
        let note = editing.document.leaves.count - 1
        editing.list.engine.scroll(toLeaf: note)
        editing.list.tile()
        #expect(!isShown(editing, leaf: leaf))
        try clickBacklink(editing, leaf: note)
        #expect(isShown(editing, leaf: leaf))
        #expect(editing.caret == DocumentPosition(index: leaf, offset: offset))
        #expect(editing.list.engine.revealedBlock == nil)
        // ⌘ held, as on a link, goes back too.
        editing.list.engine.scroll(toLeaf: note)
        editing.list.tile()
        try commandClick(editing, leaf: note, at: try backlinkPoint(editing, leaf: note))
        #expect(editing.caret == DocumentPosition(index: leaf, offset: offset))
        editing.list.engine.scroll(toLeaf: note)
        editing.list.tile()
        try editing.clickText(note, 3)
        #expect(editing.list.engine.revealedBlock == editing.document.leaves[note].id)
    }

    /// In a read-only file, where no caret goes, the link back selects the marker; a note nothing names shows its source
    /// as a click anywhere on it does.
    @Test
    func aLinkBackSelectsTheMarkerWhereNoCaretGoes() throws {
        let editing = Editing("First[^1].\n\n\(Self.filler)\n\n[^1]: The note.\n\n[^2]: Unnamed.\n")
        defer { editing.close() }
        let unnamed = editing.document.leaves.count - 1
        editing.list.engine.scroll(toLeaf: unnamed)
        editing.list.tile()
        try clickBacklink(editing, leaf: unnamed)
        #expect(editing.list.engine.revealedBlock == editing.document.leaves[unnamed].id)
        editing.list.isEditable = false
        editing.list.engine.concealSource(unlessShowing: nil)
        #expect(!isShown(editing, leaf: 0))
        try clickBacklink(editing, leaf: unnamed - 1)
        #expect(isShown(editing, leaf: 0))
        let marker = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 0, offset: 6))
        #expect(editing.list.engine.selection == marker)
    }

    /// A marker far down a paragraph taller than the window is scrolled to where the link back can only select it, and
    /// ⌘-click on the marker of a note showing its source selects that source in its own view.
    @Test
    func aLinkBackShowsAMarkerFarDownATallBlock() throws {
        let tall = Array(repeating: "A long paragraph that goes on.", count: 300).joined(separator: " ")
        let editing = Editing("\(tall) End[^1].\n\n[^1]: The note.\n")
        defer { editing.close() }
        editing.list.isEditable = false
        editing.list.engine.scroll(toLeaf: 1)
        editing.list.tile()
        try clickBacklink(editing, leaf: 1)
        let view = try #require(Self.view(editing, leaf: 0))
        let offset = try #require(editing.list.engine.selection?.focus.offset)
        let marker = editing.list.engine.caretRect(in: view, at: offset)
        #expect(editing.list.contentView.bounds.intersects(marker))

        editing.list.isEditable = true
        editing.place(1, 2)
        try commandClick(editing, leaf: 0, at: offset - 1)
        let note = try #require(Self.view(editing, leaf: 1))
        #expect(editing.window.firstResponder === note)
        #expect(note.selectedRange() == NSRange(location: 0, length: (note.string as NSString).length))
    }

    /// VoiceOver presses a marker as a link to its note, and a note's opening as a link back to its first marker.
    @Test
    func voiceOverPressesAMarkerAndANotesOpening() throws {
        let editing = Editing("See[^1] here[^2].\n\n[^1]: A note.\n  [^2]: Another.\n")
        defer { editing.close() }
        let length = editing.list.canvas.accessibilityNumberOfCharacters()
        let string = try #require(editing.list.accessibilityAttributedText(in: NSRange(location: 0, length: length)))
        let marker = try #require(string.attribute(.accessibilityAttachment, at: 3, effectiveRange: nil) as? InlineAccessibilityElement)
        #expect(marker.accessibilityRole() == .link)
        #expect(marker.accessibilityLabel() == "Footnote 1")
        let opening = (string.string as NSString).range(of: "[^1]:")
        var covered = NSRange()
        let back = try #require(
            string.attribute(.accessibilityLink, at: opening.location, effectiveRange: &covered) as? InlineAccessibilityElement
        )
        #expect(covered == opening)
        #expect(back.accessibilityLabel() == "Back to reference")
        #expect(marker.accessibilityPerformPress())
        #expect(editing.list.engine.selection?.anchor == DocumentPosition(index: 1, offset: 0))
        #expect(back.accessibilityPerformPress())
        #expect(editing.caret == DocumentPosition(index: 0, offset: 4))
        // A second note in the block, indented, has its own.
        let second = (string.string as NSString).range(of: "[^2]:")
        let other = try #require(string.attribute(.accessibilityLink, at: second.location, effectiveRange: &covered) as? InlineAccessibilityElement)
        #expect(covered == second)
        #expect(other.accessibilityPerformPress())
        #expect(editing.caret == DocumentPosition(index: 0, offset: 10))
    }
}
