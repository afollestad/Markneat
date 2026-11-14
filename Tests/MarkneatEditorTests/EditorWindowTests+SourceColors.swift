import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Source mode's colors far down a file: the state a fence carries reaches lines a jump lands on, from the text as
/// loaded and after edits above them.
extension EditorWindowTests {
    @Test
    func sourceEditorColorsAFenceFarDownAndFollowsEditsAboveIt() throws {
        let controller = SourceEditorController()
        let lines = (0..<3_000).map { "Line \($0) with `code` in it" }
        controller.load(lines.joined(separator: "\n") + "\n```\n# inside the fence\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let layoutManager = try #require(textView.layoutManager)
        func colorOfLastLine() -> NSColor? {
            let text = textView.string as NSString
            let index = text.range(of: "inside the fence", options: .backwards).location
            return layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
        }
        func drawAtTheEnd() {
            textView.scrollToEndOfDocument(nil)
            textView.viewWillDraw()
        }

        drawAtTheEnd()
        #expect(colorOfLastLine() == .systemPurple)

        // Opened at the top, a fence makes the one far down its closer: the last line is a heading's again.
        textView.insertText("```\n", replacementRange: NSRange(location: 0, length: 0))
        drawAtTheEnd()
        #expect(colorOfLastLine() == Self.accent)

        textView.insertText("", replacementRange: NSRange(location: 0, length: 4))
        drawAtTheEnd()
        #expect(colorOfLastLine() == .systemPurple)
    }

    /// A file ending in a fence's closer and a line feed: what's typed after it, from the line at the very end, isn't
    /// code, even far enough down that coloring starts there.
    @Test
    func sourceEditorKnowsAFenceClosedAtTheVeryEnd() throws {
        let controller = SourceEditorController()
        controller.load("```\ncode\n```\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let layoutManager = try #require(textView.layoutManager)
        let typed = (0..<300).map { "Line \($0) after the code" }.joined(separator: "\n") + "\n# After"
        textView.insertText(typed, replacementRange: NSRange(location: 13, length: 0))
        textView.scrollToEndOfDocument(nil)
        textView.viewWillDraw()
        let index = (textView.string as NSString).range(of: "After", options: .backwards).location
        let color = layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
        #expect(color == Self.accent)
    }

    /// An edit that takes only the line feed of a CRLF changes where the line above ends: the fence it opened still
    /// colors the lines below, even far enough down that coloring starts there.
    @Test
    func sourceEditorRereadsTheLineAboveAnEditAtALinesStart() throws {
        let controller = SourceEditorController()
        let code = (0..<300).map { "let line\($0) = \($0)\r\n" }.joined()
        controller.load("```\r\n" + code + "# still code\r\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let layoutManager = try #require(textView.layoutManager)
        // Straight to the storage, as a replace can: typing and Backspace take a CRLF whole.
        textView.textStorage?.replaceCharacters(in: NSRange(location: 4, length: 1), with: "")
        textView.scrollToEndOfDocument(nil)
        textView.viewWillDraw()
        let index = (textView.string as NSString).range(of: "still code").location
        let color = layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
        #expect(color == .systemPurple)
    }
}
