import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Source mode's colors for a fence's code: the rendered view's token colors for the language it names, over the text's
/// own color, through edits above, inside, and to the fence itself.
extension EditorWindowTests {
    @Test
    func sourceEditorColorsAFencesCodeByItsLanguage() throws {
        let editor = try SourceColorProbe("Intro\n\n```swift\nlet name = \"Kyoto\" // trip\nname.count\n```\n\n```mermaid\nlet x\n```\n")
        defer { editor.close() }
        #expect(editor.colors(of: "let") == [CodeHighlighting.color(for: .keyword)])
        #expect(editor.colors(of: "\"Kyoto\"") == [CodeHighlighting.color(for: .string)])
        #expect(editor.colors(of: "// trip") == [CodeHighlighting.color(for: .comment)])
        // Neither keyword nor anything else: the text's own color, on the code's background.
        #expect(editor.colors(of: "name.count") == [nil])
        #expect(editor.background(of: "name.count") == .quaternarySystemFill)
        // A language the tokenizer doesn't know colors nothing.
        #expect(editor.colors(of: "let x") == [nil])
        #expect(editor.background(of: "let x") == .quaternarySystemFill)
    }

    /// A block is tokenized whole, so a comment over several lines colors its middle; behind a quote's markers, and with
    /// CRLF line endings, its code lines up with the text still.
    @Test
    func sourceEditorTokenizesAFenceWhole() throws {
        let editor = try SourceColorProbe("> ```swift\r\n> /* one\r\n> two\r\n> three */ let x = 1\r\n> ```\r\n")
        defer { editor.close() }
        #expect(editor.colors(of: "two") == [CodeHighlighting.color(for: .comment)])
        #expect(editor.colors(of: "three */") == [CodeHighlighting.color(for: .comment)])
        #expect(editor.colors(of: "let") == [CodeHighlighting.color(for: .keyword)])
        #expect(editor.colors(of: "1") == [CodeHighlighting.color(for: .number)])
        // The quote's markers keep their own color, inside the comment too.
        let marker = (editor.textView.string as NSString).range(of: "> two").location
        #expect(editor.color(at: marker) == .tertiaryLabelColor)
    }

    /// Edits above a block move its colors with it, an edit inside it colors it afresh, and one to its info string
    /// recolors it as the language it names now.
    @Test
    func sourceEditorRecolorsAFenceThroughEdits() throws {
        let editor = try SourceColorProbe("```swift\nlet a = 1\n```\n\n```swift\nvar b = 2\n```\n")
        defer { editor.close() }
        #expect(editor.colors(of: "var") == [CodeHighlighting.color(for: .keyword)])

        editor.insert("Notes\n\n", at: 0)
        #expect(editor.colors(of: "let") == [CodeHighlighting.color(for: .keyword)])
        #expect(editor.colors(of: "var") == [CodeHighlighting.color(for: .keyword)])
        #expect(editor.colors(of: "b = ") == [nil])

        // A comment opened in the first block reaches no further than its closer.
        editor.insert("/* ", at: editor.location(of: "let"))
        #expect(editor.colors(of: "let a") == [CodeHighlighting.color(for: .comment)])
        #expect(editor.colors(of: "var") == [CodeHighlighting.color(for: .keyword)])

        editor.insert("\"two\" + ", at: editor.location(of: "2"))
        #expect(editor.colors(of: "\"two\"") == [CodeHighlighting.color(for: .string)])
        #expect(editor.colors(of: "2") == [CodeHighlighting.color(for: .number)])

        let info = (editor.textView.string as NSString).range(of: "swift", options: .backwards)
        editor.textView.insertText("text", replacementRange: info)
        editor.draw()
        #expect(editor.colors(of: "var") == [nil])
        #expect(editor.colors(of: "let a") == [CodeHighlighting.color(for: .comment)])
    }

    /// Past `CodeHighlighting.maximumLength`, a block shows uncolored, as the rendered view shows one.
    @Test
    func sourceEditorLeavesAHugeFenceUncolored() throws {
        let lines = String(repeating: "let x = 1\n", count: CodeHighlighting.maximumLength / 10 + 1)
        let editor = try SourceColorProbe("```swift\n" + lines + "```\n")
        defer { editor.close() }
        #expect(editor.colors(of: "let") == [nil])
        #expect(editor.background(of: "let") == .quaternarySystemFill)
    }
}

/// Source mode hosted on a text, drawn once, and the colors on its text.
private struct SourceColorProbe {
    let host: NSWindow
    let textView: NSTextView
    let layoutManager: NSLayoutManager

    init(_ text: String) throws {
        let controller = SourceEditorController()
        controller.load(text)
        host = EditorWindowTests.host(controller)
        textView = try #require(controller.textView)
        layoutManager = try #require(textView.layoutManager)
        draw()
    }

    func close() {
        host.close()
    }

    /// What AppKit does before the next draw, which an off-screen layer-backed window doesn't do synchronously.
    func draw() {
        textView.viewWillDraw()
    }

    func insert(_ string: String, at location: Int) {
        textView.insertText(string, replacementRange: NSRange(location: location, length: 0))
        draw()
    }

    /// Where `string` first is.
    func location(of string: String) -> Int {
        (textView.string as NSString).range(of: string).location
    }

    /// The temporary foreground colors over `string`, where it first is, one for each run of it in a color, in order:
    /// `[nil]` for none.
    func colors(of string: String) -> [NSColor?] {
        let range = (textView.string as NSString).range(of: string)
        var colors: [NSColor?] = []
        var location = range.location
        while location < NSMaxRange(range) {
            var effective = NSRange()
            let color = layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: location, longestEffectiveRange: &effective, in: range)
            colors.append(color as? NSColor)
            location = NSMaxRange(effective)
        }
        return colors
    }

    func color(at index: Int) -> NSColor? {
        layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
    }

    func background(of string: String) -> NSColor? {
        let index = location(of: string)
        return layoutManager.temporaryAttribute(.backgroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
    }
}
