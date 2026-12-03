import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
import MarkneatTestSupport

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
        func colorOfLastLine(_ attribute: NSAttributedString.Key = .foregroundColor) -> NSColor? {
            let text = textView.string as NSString
            let index = text.range(of: "inside the fence", options: .backwards).location
            return layoutManager.temporaryAttribute(attribute, atCharacterIndex: index, effectiveRange: nil) as? NSColor
        }
        func drawAtTheEnd() {
            textView.scrollToEndOfDocument(nil)
            textView.viewWillDraw()
        }

        drawAtTheEnd()
        #expect(colorOfLastLine(.backgroundColor) == .quaternarySystemFill)

        // Opened at the top, a fence makes the one far down its closer: the last line is a heading's again.
        textView.insertText("```\n", replacementRange: NSRange(location: 0, length: 0))
        drawAtTheEnd()
        #expect(colorOfLastLine() == Self.accent)

        textView.insertText("", replacementRange: NSRange(location: 0, length: 4))
        drawAtTheEnd()
        #expect(colorOfLastLine() == nil)
        #expect(colorOfLastLine(.backgroundColor) == .quaternarySystemFill)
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
        let color = layoutManager.temporaryAttribute(.backgroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
        #expect(color == .quaternarySystemFill)
    }

    /// After edits anywhere (fences opened and closed, front matter, CRLFs, deletions), several at a time and often near
    /// each other, every line starts in the state the lexer reads the whole text to give it, asked in any order and with
    /// lines colored along the way: what's kept from below an edit is taken only once a scan is back in step with it.
    @Test(arguments: [0x50CE, 0xF00D, 0xBEEF, 0xCAFE, 0xD00D, 0x1DEA] as [UInt64])
    func sourceStatesAfterEditsMatchAWholeRead(seed: UInt64) throws {
        var generator = SeededGenerator(seed: seed)
        let pieces = ["```\n", "~~~~\n", "````swift\n", "```\r\n", "---\n", "text `x`\n", "# head\n", "\n", "    ```\n", "\r\n"]
        let start = (0..<200).map { _ in pieces[Int.random(in: 0..<pieces.count, using: &generator)] }.joined()
        let controller = SourceEditorController()
        controller.load(start)
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let highlighter = try #require(textView.highlighter)
        let storage = try #require(textView.textStorage)
        var last = 0
        for step in 0..<300 {
            // A few edits before anything reads the states, often near the last one: inside or above what an earlier
            // edit kept aside.
            for _ in 0..<Int.random(in: 1...3, using: &generator) {
                let length = storage.length
                let near = min(max(last + Int.random(in: -60...60, using: &generator), 0), length)
                let location = Bool.random(using: &generator) ? near : Int.random(in: 0...length, using: &generator)
                let removed = Int.random(in: 0..<3, using: &generator) == 0 ? min(Int.random(in: 1...12, using: &generator), length - location) : 0
                let inserted = removed > 0 && Bool.random(using: &generator) ? "" : pieces[Int.random(in: 0..<pieces.count, using: &generator)]
                storage.replaceCharacters(in: NSRange(location: location, length: removed), with: inserted)
                last = location
            }
            let text = storage.string as NSString
            let expected = MarkdownLineLexer.stateChanges(in: storage.string)
            var lineStarts: [Int] = []
            var lineStart = 0
            while lineStart < text.length {
                lineStarts.append(lineStart)
                lineStart = NSMaxRange(text.lineRange(for: NSRange(location: lineStart, length: 0)))
            }
            for _ in 0..<Int.random(in: 0...4, using: &generator) {
                if Bool.random(using: &generator), let line = lineStarts.randomElement(using: &generator) {
                    textView.scrollRangeToVisible(NSRange(location: line, length: 0))
                    textView.viewWillDraw()
                }
                guard let line = lineStarts.randomElement(using: &generator) else {
                    continue
                }
                let wanted = expected.last { $0.start <= line }?.state ?? .normal
                #expect(highlighter.state(at: line, in: text) == wanted, "step \(step) at \(line)")
            }
        }
    }
}
