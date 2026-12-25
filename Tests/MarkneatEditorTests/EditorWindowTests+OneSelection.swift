import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// One selection shows at a time, though each block is a text view that keeps its own, and nothing of it stays drawn once
/// it's let go.
extension EditorWindowTests {
    enum NextSelection: CaseIterable {
        case click, drag, appKits, droppedText
    }

    @Test(arguments: NextSelection.allCases)
    func selectingInAnotherBlockLetsGoOfTheFirsts(next: NextSelection) throws {
        let editing = Editing("First words here.\n\nSecond words here.\n")
        defer { editing.close() }
        let first = try editing.block(0), second = try editing.block(1)
        try editing.drag(from: editing.point(0, 0), through: [editing.point(0, 5)])
        try #require(first.selectedRange() == NSRange(location: 0, length: 5))

        let selected: NSRange
        switch next {
        case .click:
            try editing.clickText(1, 3)
            selected = NSRange(location: 3, length: 0)
        case .drag:
            try editing.drag(from: editing.point(1, 0), through: [editing.point(1, 6)])
            selected = NSRange(location: 0, length: 6)
        case .appKits:
            // As a double-click: the press gives the block the keyboard, then its text view selects.
            editing.window.makeFirstResponder(second)
            second.setSelectedRange(NSRange(location: 7, length: 5))
            selected = NSRange(location: 7, length: 5)
        case .droppedText:
            #expect(editing.drop(Drag(of: "Third", at: editing.point(at: 0, in: second)), on: second) == .copy)
            selected = NSRange(location: 0, length: 5)
        }
        #expect(first.selectedRange().length == 0)
        #expect(editing.focused === second)
        #expect(second.selectedRange() == selected)
    }

    /// From where the selection began, not its start, which is all that's left of it by the `mouseDown`.
    @Test
    func aShiftClickInAnotherBlockExtendsTheFirstsSelection() throws {
        let editing = Editing("First words here.\n\nSecond words here.\n")
        defer { editing.close() }
        try editing.drag(from: editing.point(0, 11), through: [editing.point(0, 6)])
        try #require(editing.block(0).anchorLocation == 11)

        let second = try editing.block(1)
        let press = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: editing.point(1, 6), modifierFlags: .shift, timestamp: 0,
            windowNumber: editing.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        editing.list.currentEvent = { press }
        editing.list.dragEvents = { _ in }
        editing.window.makeFirstResponder(second)
        second.mouseDown(with: press)
        let extended = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 11), focus: DocumentPosition(index: 1, offset: 6))
        #expect(editing.list.engine.selection == extended)
    }

    @Test
    func lettingGoOfASelectionRedrawsPastItsBlock() throws {
        let editing = Editing("Some words \u{FFFC}.\n")
        defer { editing.close() }
        editing.place(0, 0)
        let block = try editing.block(0)
        let area = try Self.areaRedrawn(in: block) { block.setSelectedRange(NSRange(location: 0, length: 0)) }
        #expect(area.maxY > block.bounds.maxY)
    }

    @Test
    func askingForAnEmptyAreaRedrawsNothing() throws {
        let editing = Editing("Some words \u{FFFC}.\n")
        defer { editing.close() }
        editing.place(0, 0)
        let block = try editing.block(0)
        #expect(try Self.areaRedrawn(in: block) { block.setNeedsDisplay(.zero) } == .zero)
    }

    @Test
    func lettingGoOfASelectionInSourceRedrawsPastItsLine() throws {
        let controller = SourceEditorController()
        controller.load("Some words \u{FFFC}.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let view = try #require(controller.textView)
        let area = try Self.areaRedrawn(in: view) { view.setSelectedRange(NSRange(location: 0, length: 0)) }
        let line = try #require(view.layoutManager).lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        #expect(area.maxY >= view.textContainerOrigin.y + line.maxY + 1)
    }

    /// What `view` redraws for `change`, made with a word selected in its first line, which holds a U+FFFC to draw in.
    private static func areaRedrawn(in view: NSTextView, for change: () -> Void) throws -> CGRect {
        let text = try #require(view.textStorage), cell = AreaCell()
        let place = (text.string as NSString).range(of: "\u{FFFC}")
        try #require(place.length == 1)
        text.addAttribute(.attachment, value: cell.makeAttachment(), range: place)
        view.setSelectedRange(NSRange(location: 5, length: 5))
        CATransaction.flush()
        try #require(cell.area != .zero)

        cell.area = .zero
        change()
        CATransaction.flush()
        return cell.area
    }
}

/// Notes the area being redrawn, which only something drawing can see: reading a view's picture draws it all again.
private nonisolated final class AreaCell: AttachmentCell, @unchecked Sendable {
    @MainActor var area = CGRect.zero

    override func cellSize() -> CGSize {
        CGSize(width: 10, height: 10)
    }

    @MainActor
    override func draw(in frame: CGRect, scale: CGFloat) {
        area = NSGraphicsContext.current?.cgContext.boundingBoxOfClipPath ?? .zero
    }
}
