import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Marks typed after a character they join into one (an accent, a Thai tone mark, a skin tone): they go where that
/// character is, so a span's edge never cuts what shows as one character in two.
extension EditorWindowTests {
    /// A mark typed at a code span's or link's end that joins its last character (an accent, a Thai tone mark, a skin
    /// tone) goes in with it, which shows as one character, rather than splitting it at the span's edge (the code's `e`
    /// shown at body size). A letter there, or a mark after a line break, starts its own character outside.
    @Test(arguments: [
        ("Text `code` here.\n", 9, "\u{0301}", "Text `codé` here.\n"),
        ("See [กา](https://x.y) now\n", 6, "\u{0E48}", "See [กา่](https://x.y) now\n"),
        ("Wave `👋` now\n", 7, "\u{1F3FD}", "Wave `👋🏽` now\n"),
        ("Text `code` here.\n", 9, "s", "Text `code`s here.\n"),
        ("One\\\ntwo\n", 4, "\u{0301}", "One\\\n\u{0301}two\n"),
        ("One\ntwo\n", 4, "\u{0301}", "One\n\u{0301}two\n"),
        // Text that goes on past the mark goes where typing would, mark and all.
        ("Text `code` here.\n", 9, "\u{0301} and more", "Text `code`\u{0301} and more here.\n")
    ])
    func aMarkJoinsTheCharacterBeforeIt(markdown: String, offset: Int, typed: String, expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, offset)
        editing.type(typed)
        #expect(editing.markdown == expected)
        let storage = try #require(editing.focused?.textStorage)
        let joined = (storage.string as NSString).rangeOfComposedCharacterSequence(at: offset - 1)
        var fonts = Set<CGFloat>()
        storage.enumerateAttribute(.font, in: joined) { value, _, _ in
            fonts.insert((value as? NSFont)?.pointSize ?? 0)
        }
        #expect(fonts.count == 1)
    }

    /// Once the mark is in, typing goes on as it would have: a style turned off at the caret (⌘B) stays off, though the
    /// mark took the bold of the letter it joins.
    @Test
    func typingAfterAJoinedMarkGoesOnAsBefore() throws {
        let editing = Editing("Some **bold** end\n")
        defer { editing.close() }
        editing.place(0, 9)
        try #require(editing.focused).toggleTypingStyle(.bold)
        editing.type("\u{0301}")
        editing.type("x")
        #expect(editing.markdown == "Some **bold\u{0301}**x end\n")
    }

    /// A mark after an image or a raw HTML tag joins it on screen, but each is saved as its own syntax: the mark is text
    /// after it (in the link an image is in), and the save reads back as the view shows.
    @Test(arguments: [
        ("A [![pic](p.png)](https://x.y) b\n", 3, "A [![pic](p.png)\u{0301}](https://x.y) b\n"),
        ("A <span>x</span> b\n", 16, "A <span>x</span>\u{0301} b\n")
    ])
    func aMarkAfterSyntaxOfItsOwnIsText(markdown: String, offset: Int, expected: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, offset)
        editing.type("\u{0301}")
        let saved = MarkdownSerializer.serialize(editing.document)
        #expect(String(utf8: saved.bytes) == expected)
        #expect(!saved.isReparsed)
    }
}
