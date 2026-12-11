import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// A code block's sideways extent: as wide as its widest line.
extension EditorWindowTests {
    /// Edited, code stays as wide as its widest line, rather than its container's 10,000,000 points, which had it scroll
    /// sideways into blank panel.
    @Test
    func codeStaysAsWideAsItsLinesThroughAnEdit() throws {
        let long = String(repeating: "word ", count: 60)
        let editing = Editing("```\n\(long)\nshort\n```\n\nAfter.\n")
        defer { editing.close() }
        let view = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        let width = view.contentWidth
        #expect(width > view.host?.frame.width ?? .infinity)
        editing.place(0, (long as NSString).length + 6)
        editing.type("x")
        let edited = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        #expect(edited.contentWidth == width)
        #expect(edited.frame.width == width)
    }

    /// Typed at the end of a line past the host's edge, code widens before the host scrolls to the caret, which so stays
    /// in view: the block is as wide as its text, no wider, so the order matters.
    @Test
    func typingPastTheHostsEdgeKeepsTheCaretInView() throws {
        let long = String(repeating: "word ", count: 60)
        let editing = Editing("```\n\(long)\n```\n\nAfter.\n")
        defer { editing.close() }
        editing.place(0, (long as NSString).length)
        editing.type("abcd")
        let view = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        let host = try #require(view.host)
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        let caret = view.selectedRange().location
        #expect(caret == (long as NSString).length + 4)
        var glyph = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: NSRange(location: caret - 1, length: 1),
                                                                         actualCharacterRange: nil), in: container)
        glyph.origin.x += view.textContainerOrigin.x
        glyph.origin.y += view.textContainerOrigin.y
        #expect(host.contentView.bounds.minX > 0)
        #expect(host.contentView.bounds.contains(NSPoint(x: glyph.maxX, y: glyph.midY)), "\(glyph) in \(host.contentView.bounds)")
    }
}
