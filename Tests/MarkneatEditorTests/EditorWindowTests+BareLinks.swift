import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Typing at a bare link's end, or in it.
extension EditorWindowTests {
    /// A bare link goes on showing its own address: typed against, it takes in what GFM would (the view showing it
    /// so, and the caret staying where it was typed), but not a `.` it leaves off until more follows, nor a space; typed
    /// into, it goes to the address it shows.
    @Test
    func bareLinksFollowTheirAddress() throws {
        let editing = Editing("See https://example.com now\n")
        defer { editing.close() }
        editing.place(0, 23)
        Self.typeEach("/docs.", in: editing)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See https://example.com/docs. now\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 29))
        let view = try #require(editing.focused)
        let shown = try #require(view.textStorage)
        #expect(shown.attribute(.toolTip, at: 27, effectiveRange: nil) as? String == "https://example.com/docs")
        #expect(shown.attribute(.toolTip, at: 28, effectiveRange: nil) == nil)
        editing.type("x")
        editing.type(" ")
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See https://example.com/docs.x  now\n")
        editing.place(0, 15)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "See https://exmple.com/docs.x  now\n")
    }

    /// Backspaced past the punctuation GFM leaves off (`.com` to `.`), a bare link takes in what's typed next.
    @Test(arguments: [
        ("https://example.com", 3, "org/a.b", "https://example.org/a.b"), ("https://x.example/a.txt", 4, ".html", "https://x.example/a.html"),
        ("https://x.example/p?q=1", 4, ".html", "https://x.example/p.html"), ("me@example.com", 3, "co.uk", "me@example.co.uk"),
        ("me@example.com", 4, ".co.uk", "me@example.co.uk")
    ])
    func aBareLinkBackspacedPastItsDotTakesInWhatsTypedNext(link: String, count: Int, typed: String, expected: String) {
        for after in [" now", ". Now", ") now", ""] {
            let editing = Editing("See \(link)\(after)\n")
            defer { editing.close() }
            editing.place(0, 4 + link.utf16.count)
            for _ in 0..<count {
                editing.press(#selector(NSResponder.deleteBackward(_:)))
            }
            Self.typeEach(typed, in: editing)
            #expect(editing.markdown == "See \(expected)\(after)\n")
            let content = editing.document.content(at: 0).asInline
            #expect(content.spans.map { String(decoding: Array(content.text.utf16)[$0.range], as: UTF16.self) } == [expected])
        }
    }

    @Test(arguments: [
        "see **https://x.example is &amp; it** now\n", "__https://x.example__ now\n", "**See https://x.example &amp; __so__** x\n",
        "- **https://x.example**\n"
    ], [" ", "\"", "é", ",", "."])
    func aKeyTypedAfterABareLinkAndDeletedLeavesItsRunAsWritten(markdown: String, key: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        let text = editing.document.content(at: 0).asInline.text
        editing.place(0, try #require(text.range(of: "https://x.example")).upperBound.utf16Offset(in: text))
        editing.type(key)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == markdown)
    }

    /// Put on, and taken off again.
    @Test(arguments: [(1, "See **<https://x.example/a/page.html>** now\n"), (2, "See https://x.example/a/page.html now\n")])
    func aBareLinkJustStyledIsTypedOnWhole(times: Int, expected: String) throws {
        let editing = Editing("See https://x.example/a now\n")
        defer { editing.close() }
        for _ in 0..<times {
            editing.place(0, 4)
            try #require(editing.focused).setSelectedRange(NSRange(location: 4, length: 19))
            editing.focused?.formatInline(Self.sender(EditorCommandTag.of(InlineFormat.bold)))
        }
        editing.place(0, 23)
        Self.typeEach("/page.html", in: editing)
        #expect(editing.markdown == expected)
    }

    /// Bold over the start of a link's text, then a key typed at the link's end.
    @Test
    func aStyleOverPartOfABareLinkIsWrittenOnceMoreIsTyped() throws {
        let editing = Editing("See https://x.example/docs now\n")
        defer { editing.close() }
        editing.place(0, 4)
        try #require(editing.focused).setSelectedRange(NSRange(location: 4, length: 5))
        editing.focused?.formatInline(Self.sender(EditorCommandTag.of(InlineFormat.bold)))
        let bolded = editing.markdown
        editing.place(0, 26)
        editing.type("s")
        #expect(editing.document.content(at: 0).asInline.spans.contains { $0.style == .strong(.asterisk) })
        #expect(bolded.contains("**"))
        #expect(editing.markdown == bolded.replacing("/docs", with: "/docss"))
    }

    @Test(arguments: [
        ("see **https://x.example is &amp; it** now\n", 4, "the ", "see the **https://x.example is &amp; it** now\n"),
        ("see <u>https://x.example</u>. Now\n", 22, " b", "see <u>https://x.example</u>. b Now\n"),
        ("a &amp; __b__ **https://x.example** c\n", 23, "/d", "a &amp; __b__ **<https://x.example/d>** c\n")
    ])
    func typingByAStyledBareLinkLeavesTheRestAsWritten(markdown: String, offset: Int, typed: String, expected: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, offset)
        Self.typeEach(typed, in: editing)
        #expect(editing.markdown == expected)
    }

    @Test(arguments: [
        // A blank the parser trims.
        ("- https://x.example \n- b\n", "- https://x.example/page.html\n- b\n"),
        ("**https://x.example**\n", "**<https://x.example/page.html>**\n"),
        ("*Docs: https://x.example now*\n", "*Docs: <https://x.example/page.html> now*\n"),
        ("**<https://x.example>** now\n", "**<https://x.example/page.html>** now\n")
    ])
    func aBareLinkTakesInAnAddressTypedOn(markdown: String, expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        let link = try #require(editing.document.content(at: 0).asInline.text.range(of: "https://x.example"))
        editing.place(0, link.upperBound.utf16Offset(in: editing.document.content(at: 0).asInline.text))
        // A slip, put right.
        Self.typeEach("/pagw", in: editing)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        Self.typeEach("e.html", in: editing)
        #expect(editing.markdown == expected)
    }

    struct Backspaced: Sendable {
        let link: String
        let typed: String
        let rest: String
        let expected: String
    }

    /// The save comes as the link ends at a mark that a link's end leaves out.
    @Test(arguments: [
        Backspaced(link: "https://x.example", typed: "/page.h", rest: "html", expected: "https://x.example/page.html"),
        Backspaced(link: "https://x.example", typed: "/a_b", rest: "c", expected: "https://x.example/a_c"),
        Backspaced(link: "me@x.example", typed: ".u", rest: "uk", expected: "me@x.example.uk")
    ], [") now", ". Now", ", b", " now", "” now", "’s", "* now", "] now", "—b"])
    func aSlipDeletedBeforeASaveLeavesABareLinkItsAddress(_ test: Backspaced, after: String) {
        let editing = Editing("(see \(test.link)\(after)\n")
        defer { editing.close() }
        let start = 5 + test.link.utf16.count
        editing.place(0, start)
        Self.typeEach(test.typed, in: editing)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.list.setDocument(MarkdownSerializer.serialize(editing.document).document)
        editing.place(0, start + test.typed.utf16.count - 1)
        Self.typeEach(test.rest, in: editing)
        #expect(editing.markdown == "(see \(test.expected)\(after)\n")
    }

    /// The end of a link's address replaced by a mark, or one typed after it, then a save before more is typed.
    @Test(arguments: [
        Backspaced(link: "https://x.example/page.html", typed: "?", rest: "q=1", expected: "https://x.example/page?q=1"),
        Backspaced(link: "https://x.example/page.html", typed: "_", rest: "v2", expected: "https://x.example/page_v2"),
        Backspaced(link: "https://x.example/page.html", typed: ".", rest: "md", expected: "https://x.example/page.md"),
        Backspaced(link: "https://x.example:8080", typed: ":", rest: "80", expected: "https://x.example:80")
    ], [" now", "* now", "”"])
    func anEndReplacedAroundASaveLeavesABareLinkItsAddress(_ test: Backspaced, after: String) throws {
        let editing = Editing("see \(test.link)\(after)\n")
        defer { editing.close() }
        let end = 4 + test.link.utf16.count
        let replaced = 4 + (try #require(test.link.lastIndex(of: test.typed == ":" ? ":" : "."))).utf16Offset(in: test.link)
        editing.list.engine.select(anchor: .init(index: 0, offset: replaced), focus: .init(index: 0, offset: end))
        editing.type(test.typed)
        editing.list.setDocument(MarkdownSerializer.serialize(editing.document).document)
        editing.place(0, replaced + 1)
        Self.typeEach(test.rest, in: editing)
        #expect(editing.markdown == "see \(test.expected)\(after)\n")
    }

    /// A link before a Shift-Return, or text with no space after it, is saved in `<…>`.
    @Test(arguments: [
        ("请看<https://x.example>,很好\n", ",", "iOS", "请看<https://x.example>,iOS很好\n"),
        ("官网<https://x.example>:下载\n", "example:", "Mac", "官网<https://x.example>:Mac下载\n"),
        ("官网<https://x.example>下载\n", "https://x.example", ":8080", "官网<https://x.example:8080>下载\n"),
        ("詳細は<https://x.example/a>を参照\n", "example/a", ".html", "詳細は<https://x.example/a.html>を参照\n"),
        ("see <https://x.example/a>\\\nnext\n", "example/a", ".html", "see <https://x.example/a.html>\\\nnext\n")
    ])
    func aLinkInBracketsTakesInOnlyMoreOfItsAddress(markdown: String, after: String, typed: String, expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        let text = editing.document.content(at: 0).asInline.text
        editing.place(0, try #require(text.range(of: after)).upperBound.utf16Offset(in: text))
        Self.typeEach(typed, in: editing)
        #expect(editing.markdown == expected)
    }

    @Test(arguments: [
        ("See <https://x.example>. Then\n", 5, "See <https://x.example>.\n"), ("See <https://x.example>.\n", 1, "See <https://x.example>\n"),
        ("请看<https://x.example>?a\n", 1, "请看<https://x.example>?\n"), ("请看<https://x.example>,a\n", 1, "请看<https://x.example>,\n")
    ])
    func backspacingToThePunctuationAfterALinkInBracketsKeepsBoth(markdown: String, count: Int, expected: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, editing.document.content(at: 0).asInline.length)
        for _ in 0..<count {
            editing.press(#selector(NSResponder.deleteBackward(_:)))
        }
        #expect(editing.markdown == expected)
    }
}
