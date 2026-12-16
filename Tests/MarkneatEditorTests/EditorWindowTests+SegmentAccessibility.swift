import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// VoiceOver and Services in a block shown in segments.
extension EditorWindowTests {
    @Test(arguments: [false, true])
    func aCaretInASegmentReadsItsLine(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let canvas = editing.list.canvas
        let segments = try #require(editing.list.engine.segmented[editing.document.leaves[0].id])
        let offset = segments.utf16Offset(ofSegment: 2) + 10
        editing.place(0, offset)
        let start = DocumentText(editing.document).start(ofLeaf: 0)
        #expect(canvas.accessibilitySelectedTextRange() == NSRange(location: start + offset, length: 0))
        let line = canvas.accessibilityInsertionPointLineNumber()
        let range = canvas.accessibilityRange(forLine: line)
        #expect(range.contains(start + offset))
        #expect(range.length < 200)
        #expect(canvas.accessibilityLine(for: range.location) == line)
        #expect(canvas.accessibilityLine(for: NSMaxRange(range)) == line + 1)
        let frame = canvas.accessibilityFrame(for: NSRange(location: start + offset, length: 1))
        let view = try #require(editing.focused)
        let shown = editing.window.convertToScreen(view.convert(view.bounds, to: nil))
        #expect(frame.height > 0 && shown.contains(NSPoint(x: frame.midX, y: frame.midY)))
    }

    @Test
    func aCaretAtASegmentsEndReadsItsLastLine() throws {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let canvas = editing.list.canvas
        let seam = try #require(editing.list.engine.segmented[editing.document.leaves[0].id]).utf16Offset(ofSegment: 2)
        editing.place(0, seam - 1)
        editing.press(#selector(NSResponder.moveRight(_:)))
        #expect(Self.keyboardSegment(editing) == 1)
        let start = DocumentText(editing.document).start(ofLeaf: 0)
        #expect(canvas.accessibilityRange(forLine: canvas.accessibilityInsertionPointLineNumber()).contains(start + seam - 1))
    }

    @Test(arguments: [false, true])
    func servicesReadAndReplaceTextInSegments(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.tests.services.segments"))
        defer { pasteboard.releaseGlobally() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let edge = segments.utf16Offset(ofSegment: 2)
        let text = editing.text(0) as NSString
        for range in [(edge + 3)..<(edge + 8), (edge - 4)..<(edge + 4)] {
            engine.select(anchor: DocumentPosition(index: 0, offset: range.lowerBound), focus: DocumentPosition(index: 0, offset: range.upperBound))
            let selected = text.substring(with: NSRange(range))
            #expect(editing.list.servicesText() == selected.replacingOccurrences(of: "\u{2028}", with: "\n"))
            let canvas = try #require(editing.window.firstResponder?.validRequestor(forSendType: .string, returnType: .string) as? BlockListCanvas)
            pasteboard.clearContents()
            pasteboard.setString("SERVICE", forType: .string)
            #expect(canvas.readSelection(from: pasteboard))
            let now = editing.text(0) as NSString
            #expect(now.substring(with: NSRange(location: range.lowerBound, length: 7)) == "SERVICE")
            #expect(now.length == text.length - range.count + 7)
            editing.list.undo()
            #expect(editing.text(0) == text as String)
        }
    }
}
