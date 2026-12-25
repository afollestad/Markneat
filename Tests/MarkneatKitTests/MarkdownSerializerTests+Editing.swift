import Foundation
import Testing

@testable import MarkneatKit

/// Saving after edits in the rendered view: typing, deleting, Return and Backspace leave everything the edit didn't
/// touch as it was written, and the rest reading as the view shows it.
extension MarkdownSerializerTests {
    @Test(arguments: [
        ("Title\n===\n", 0, 5), ("> foo\nbar\n", 0, 7), ("Fish &amp; chips\n", 0, 12), ("Fish &amp; chips\n", 0, 0),
        ("# Title\nSome text.\n", 1, 0), ("a\n\n\nb\n", 1, 0), ("- [x] done\n", 0, 0), ("1. one\n2. two\n", 0, 0),
        ("- a\n- foo\n  - child\n", 1, 0), ("- [x] done\n  - child\n", 0, 0), ("1. one\n2. two\n   - nested\n3. three\n", 1, 0),
        ("- # Head\n", 0, 0), ("1. foo\n\n   para\n2. b\n", 1, 0), ("- foobar\n  - child\n", 0, 3),
        ("- [x] a\n- [x] b\n", 0, 1), ("Let $\\alpha$ be\n", 0, 6), ("- a\n\t- b\n\t- c\n", 1, 1),
        ("# Title\nSome text.\n", 0, 5), ("Foo\n***\nbar\n", 0, 3), ("Foo\n---\nbar\n", 0, 3), ("- foo\n***\n- bar\n", 0, 3),
        ("#\tFoo\n", 0, 1), ("> lazy start\ncontinued\n", 0, 17), ("one\r\ntwo\nthree\r\n", 0, 9), ("No newline", 0, 10)
    ])
    func returnThenBackspaceLeavesTheFile(_ markdown: String, leaf: Int, offset: Int) {
        for forward in [false, true] {
            var document = MarkdownParser.parse(SourceBuffer(markdown))
            let length = document.content(at: leaf).length
            guard let created = document.split(at: DocumentPosition(index: leaf, offset: offset)) else {
                Issue.record("\(markdown) didn't split")
                return
            }
            // Delete at the end of the empty block Return made joins the block after it.
            guard !forward || (offset == length && created + 1 < document.leaves.count) else {
                continue
            }
            document.mergeWithPrevious(at: forward ? created + 1 : created)
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == markdown, "forward: \(forward)")
        }
    }

    @Test
    func returnThenBackspaceAnywhereLeavesTheFile() {
        for fixture in Fixtures.files + Fixtures.specExamples {
            let opened = MarkdownParser.parse(fixture.source)
            for leaf in opened.leaves.indices where opened.leaves[leaf].kind.holdsInlineText {
                let length = opened.content(at: leaf).length
                for offset in Set([0, length / 2, length]) {
                    for forward in [false, true] {
                        var document = opened
                        guard let created = document.split(at: DocumentPosition(index: leaf, offset: offset)),
                              !forward || (document.content(at: created).length == 0 && created + 1 < document.leaves.count) else {
                            continue
                        }
                        document.mergeWithPrevious(at: forward ? created + 1 : created)
                        #expect(MarkdownSerializer.serialize(document).bytes == fixture.source.bytes, "\(fixture.name), leaf \(leaf) at \(offset)")
                    }
                }
            }
        }
    }

    @Test
    func aJoinTakesBackOnlyTheReturnJustMade() {
        var typed = MarkdownParser.parse(SourceBuffer("# foo\n## bar\n"))
        let created = typed.split(at: DocumentPosition(index: 0, offset: 3))
        #expect(created == 1)
        typed.replaceContent(at: 0, with: .inline(InlineContent(text: "fox")))
        typed.mergeWithPrevious(at: 1)
        #expect(String(utf8: MarkdownSerializer.serialize(typed).bytes).hasPrefix("# fox\n"))
        var elsewhere = MarkdownParser.parse(SourceBuffer("ab\n\nc\n"))
        elsewhere.split(at: DocumentPosition(index: 0, offset: 1))
        // `c` onto the split's second half, not the split taken back.
        elsewhere.mergeWithPrevious(at: 2)
        #expect(elsewhere.leaves.count == 2)
        #expect(PlainTextProjection.text(of: elsewhere.content(at: 1)) == "bc")
    }

    /// Return at the item's end: the new item saves as Markdown reads it, not as an empty line holding the item's
    /// nested list.
    @Test(arguments: ["- a\n  - child\n- b\n", "1. a\n\n   para\n2. b\n"])
    func aNewItemGoesAfterTheItemsBlocks(_ markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let created = document.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(created == 2)
        document.replaceContent(at: 2, with: .inline(InlineContent(text: "new")))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).leaves.count == document.leaves.count)
    }

    @Test(arguments: [
        ("**Note:** run `make`  \n", Int.max, "!", "**Note:** run `make`!\n"),
        ("Press\n` `\nto continue\n", Int.max, "!", "Press\n` `\nto continue!\n"),
        ("a\\\n[ ](#x)\n", 0, "!", "!a\\\n[ ](#x)\n"),
        ("Fix the parser <!-- see\n#123 --> before release.\n", 3, "ed", "Fixed the parser <!-- see\n#123 --> before release.\n"),
        ("Use a guard like `#ifndef X\n#define X` at the top.\n", 3, "d", "Used a guard like `#ifndef X\n#define X` at the top.\n"),
        ("Use _word_ here\n", 4, "re", "Use re*word* here\n"),
        ("**b** abc\u{2028}\n", 0, "x", "x**b** abc\u{2028}\n"),
        ("Email me@example.com for access &mdash; see the docs.\n", 0, "x", "xEmail me@example.com for access &mdash; see the docs.\n"),
        ("See the paper[^1] and [[Wiki Page]] here.\n", 3, "s", "Sees the paper[^1] and [[Wiki Page]] here.\n"),
        ("- \\[ ] literal box\n", 6, "x", "- \\[ ] lixteral box\n"),
        ("See [[Index]] and [^fix] here.\n", 3, "s", "Sees [[Index]] and [^fix] here.\n"),
        ("Some *emphasis* and a nice [link](https://x.y), see.\n", 25, "!", "Some *emphasis* and a nice \\![link](https://x.y), see.\n"),
        ("#daily #journal\n", Int.max, " #work", "#daily #journal #work\n"),
        ("Met with Alice\n#meeting #project-x\n", 3, "x", "Metx with Alice\n#meeting #project-x\n"),
        ("Line one\n2. It was\n", 2, "x", "Lixne one\n2. It was\n"),
        ("A claim[^1][^2] here.\n", 2, "x", "A xclaim[^1][^2] here.\n"),
        ("- [ ] Review [[Project_X]]: draft due\n", 2, "x", "- [ ] Rexview [[Project_X]]: draft due\n"),
        ("[[Index]][[Glossary]] here\n", 3, "x", "[[Ixndex]][[Glossary]] here\n"),
        ("Euler: $e^{i\\pi} + 1 = 0$ and $\\{x \\mid x > 0\\}$.\n", 27, "x", "Euler: $e^{i\\pi} + 1 = 0$ axnd $\\{x \\mid x > 0\\}$.\n"),
        ("See [[_inbox]] and [[~scratch]] now.\n", 3, "s", "Sees [[_inbox]] and [[~scratch]] now.\n"),
        ("Save $50\\%$ on $a\\,b$ today\n", 2, "x", "Saxve $50\\%$ on $a\\,b$ today\n"),
        ("A&nbsp;B and C\n", 8, "x", "A&nbsp;B and xC\n"),
        ("Codes &#123; and &#x7D; here\n", 9, "x", "Codes &#123; axnd &#x7D; here\n"),
        ("> [!tip] Remember\n", 6, ":", "> [!tip\\]: Remember\n"),
        ("Met with [[Alice]] about [[_inbox]] cleanup.\n", 25, "the ", "Met with [[Alice]] about the [[_inbox]] cleanup.\n"),
        ("Euler $e^{i\\pi}$ and [[_inbox]] now. \n", 34, "x", "Euler $e^{i\\pi}$ and [[_inbox]] noxw.\n"),
        ("Math here\n", 4, " $\\frac{a}{b} \\cdot x$", "Math $\\frac{a}{b} \\cdot x$ here\n"),
        ("[Draft\nnotes] here\n", 13, ":", "[Draft\nnotes\\]: here\n"),
        ("$x_i + y_j$\n", 3, "{j}", "$x_{j}i + y_j$\n"),
        ("![[_assets/diagram.png]]\n", 4, "x", "![[_xassets/diagram.png]]\n"),
        ("R&D budget &mdash; Q3\n", 5, "x", "R&D bxudget &mdash; Q3\n"),
        ("Third: visit www.example.org/page.\n", 13, "\\", "Third: visit \\\\[www.example.org/page](http://www.example.org/page).\n")
    ])
    func typingKeepsTheRestAsWritten(_ markdown: String, at offset: Int, typing: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("\(markdown) parsed as no paragraph")
            return
        }
        let split = min(offset, content.length)
        let typed = content.slice(0..<split).appending(InlineContent(text: typing)).appending(content.slice(split..<content.length))
        document.replaceContent(at: 0, with: .inline(typed))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == expected)
    }

    @Test(arguments: [
        ("Docs at https://example.com/docs today\n", 7, 1, "Docs at<https://example.com/docs> today\n"),
        ("See www.example.com today\n", 3, 1, "See[www.example.com](http://www.example.com) today\n"),
        ("Visit http://localhost:8080/ today\n", 6, 7, "Visit [localhost:8080/](http://localhost:8080/) today\n"),
        ("<b>see www.example.com</b> more\n", 0, 4, "<b>[www.example.com](http://www.example.com)</b> more\n"),
        ("*one* *two*\n", 3, 1, "*onetwo*\n"),
        ("*one* _two_\n", 3, 1, "*one*_two_\n"),
        ("__a__ `x` y `z` __b__\n", 3, 3, "__a__ `xz` __b__\n"),
        ("If a < b and c > d, see *this*.\n", 6, 1, "If a \\<b and c > d, see *this*.\n"),
        ("Say [x] (y) now.\n", 7, 1, "Say [x\\](y) now.\n"),
        ("Calc a*(b) c* with $\\{x\\}$ and [[_inbox]] &amp;amp; done.\n", 0, 6, "\\*(b) c* with $\\{x\\}$ and [[_inbox]] &amp;amp; done.\n")
    ])
    func deletingKeepsWhatTheViewShows(_ markdown: String, at location: Int, length: Int, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("\(markdown) parsed as no paragraph")
            return
        }
        document.replaceContent(at: 0, with: .inline(content.slice(0..<location).appending(content.slice((location + length)..<content.length))))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == expected)
    }

    /// At the top level, no prefix moves the code's columns.
    @Test
    func codeBesideAnEditKeepsItsTabs() throws {
        var split = MarkdownParser.parse(SourceBuffer("Intro.\n\n\tmake all\n\tmake install\n"))
        let created = split.split(at: DocumentPosition(index: 0, offset: 6))
        try #require(created == 1)
        split.replaceContent(at: 1, with: .inline(InlineContent(text: "More.")))
        #expect(String(utf8: MarkdownSerializer.serialize(split).bytes) == "Intro.\n\nMore.\n\n\tmake all\n\tmake install\n")

        var merged = MarkdownParser.parse(SourceBuffer("One.\n\nTwo.\n\n\tcode\n"))
        merged.mergeWithPrevious(at: 1)
        #expect(String(utf8: MarkdownSerializer.serialize(merged).bytes) == "One.Two.\n\n\tcode\n")
    }

    /// Each half keeps the source of its own part, never bytes from elsewhere in the run that happen to show the same.
    @Test(arguments: [
        ("Before $\\{a\\}$ after $\\{b\\}$.\n", "after", 2, "Before $\\{a\\}$ af\n\nter $\\{b\\}$.\n"),
        ("x\\_y, x_y\n", "x_y", 0, "x\\_y,\n\nx_y\n"),
        ("Let $\\alpha$ and [[_inbox]] be\n", "$", 0, "Let $\\alpha$ and\n\n[[_inbox]] be\n")
    ])
    func splittingAPlainRunKeepsBothHalves(_ markdown: String, at mark: String, plus delta: Int, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let text = PlainTextProjection.text(of: document.content(at: 0)) as NSString
        let offset = (mark == "$" ? text.range(of: "[[") : text.range(of: mark, options: .backwards)).location + delta
        #expect(document.split(at: DocumentPosition(index: 0, offset: offset)) == 1)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == expected)
    }

    /// The new text beside it could make the punctuation syntax: there it's written afresh, escaped as it needs, and the
    /// rest of the paragraph keeps its bytes.
    @Test
    func keptPartsNeverMeetAnEditOnPunctuation() {
        let markdown = "Euler $e^{i\\pi} + 1 = 0$ via [[_inbox]] is *neat*: takes ~5 min, or ~10 min.\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("no paragraph")
            return
        }
        let space = (content.text as NSString).range(of: " ~10").location
        document.replaceContent(at: 0, with: .inline(content.slice(0..<space).appending(content.slice((space + 1)..<content.length))))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == "Euler $e^{i\\pi} + 1 = 0$ via [[_inbox]] is *neat*: takes ~5 min, or\\~10 min.\n")
    }

    /// Typed right after a bare URL's trailing `.`, which GFM leaves out of the link.
    @Test
    func typingAfterABareLinkKeepsTheRest() {
        let markdown = "The set $\\{x\\}$ is in [[_inbox]] &amp;amp; https://example.com/guide.\nNext $\\{y\\}$ line.\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("no paragraph")
            return
        }
        let dot = (content.text as NSString).range(of: "guide.").location + 6
        let typed = content.slice(0..<dot).appending(InlineContent(text: "*")).appending(content.slice(dot..<content.length))
        document.replaceContent(at: 0, with: .inline(typed))
        let written = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(written.hasPrefix("The set $\\{x\\}$ is in [[_inbox]] &amp;amp; "))
        #expect(written.hasSuffix("\nNext $\\{y\\}$ line.\n"))
    }

    @Test(arguments: [
        ("- a\n\t- b\n", 1, 1, "- a\n\t- bx\n"),
        ("- a\n    - b\n", 1, 1, "- a\n    - bx\n"),
        (">quote\n", 0, 1, ">qxuote\n"),
        ("- item\n    continued\n", 0, 2, "- itxem\n    continued\n"),
        ("  Indented para\n", 0, 2, "  Inxdented para\n"),
        ("- [X] done\n", 0, 1, "- [X] dxone\n"),
        ("Title\n    continued\n=====\n", 0, 2, "Tixtle\n    continued\n======\n"),
        ("- a\n\n>> quote\n>> more\n", 1, 0, "- a\n\n>> xquote\n>> more\n")
    ])
    func typingKeepsLinePrefixes(_ markdown: String, leaf: Int, at offset: Int, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: leaf) else {
            Issue.record("\(markdown) has no paragraph at \(leaf)")
            return
        }
        let typed = content.slice(0..<offset).appending(InlineContent(text: "x")).appending(content.slice(offset..<content.length))
        document.replaceContent(at: leaf, with: .inline(typed))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == expected)
    }

    /// The new empty item starts blank, which puts its content two columns past its marker, so its marker stands where
    /// its siblings' do.
    @Test(arguments: [
        ("- [ ] Groceries\n\t- milk\n\t- eggs\n", 1, 4, "- [ ] Groceries\n\t- milk\n    -\n\t- eggs\n"),
        ("- a\n    - b\n    - c\n", 1, 1, "- a\n    - b\n    -\n    - c\n"),
        ("- a\n-   b\n", 1, 0, "- a\n-\n-   b\n")
    ])
    func returnInANestedListKeepsItsSiblings(_ markdown: String, leaf: Int, at offset: Int, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        _ = document.split(at: DocumentPosition(index: leaf, offset: offset))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == expected)
    }

    /// It leaves the indent that would make it more of the list's last item.
    @Test
    func anIndentedParagraphAfterAListStaysOutOfIt() {
        var merged = MarkdownParser.parse(SourceBuffer("- item\n\ntext between\n\n   para\n"))
        merged.mergeWithPrevious(at: 1)
        let mergedOutput = MarkdownSerializer.serialize(merged)
        #expect(!mergedOutput.isReparsed)
        #expect(String(utf8: mergedOutput.bytes) == "- itemtext between\n\npara\n")

        var emptied = MarkdownParser.parse(SourceBuffer("- item\n\ntext\n\n   para\n"))
        emptied.replaceContent(at: 1, with: .inline(InlineContent(text: "")))
        emptied.replaceContent(at: 2, with: .inline(InlineContent(text: "paxra")))
        let emptiedOutput = MarkdownSerializer.serialize(emptied)
        #expect(!emptiedOutput.isReparsed)
        #expect(String(utf8: emptiedOutput.bytes) == "- item\n\n\n\npaxra\n")
    }

    /// The lists now read as one, which the view didn't show.
    @Test
    func emptyingWhatSeparatedTwoListsReadsThemAgain() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n\nThen:\n\n3. b\n"))
        _ = document.split(at: DocumentPosition(index: 1, offset: 5))
        let saved = MarkdownSerializer.serialize(document)
        var reopened = saved.document
        reopened.replaceContent(at: 1, with: .inline(InlineContent(text: "")))
        let serialized = MarkdownSerializer.serialize(reopened)
        #expect(serialized.isReparsed || !serialized.unverified.isEmpty)
    }

    @Test
    func movedLazyLinesKeepTheirIndent() throws {
        var document = MarkdownParser.parse(SourceBuffer("- one\n- two\n  wraps\n lazy wrap\n"))
        let split = document.split(at: DocumentPosition(index: 0, offset: 3))
        let created = try #require(split)
        document.replaceContent(at: created, with: .inline(InlineContent(text: "x")))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == "- one\n- x\n- two\n  wraps\n lazy wrap\n")
    }

    /// An edit writes it as typed rather than escaping it as paragraph text.
    @Test
    func aFootnoteAfterDefinitionsStaysAFootnote() {
        var document = MarkdownParser.parse(SourceBuffer("[home]: https://example.com\n[^1]: First note with detail.\n[^2]: Second note.\n"))
        #expect(document.leaves.map(\.kind) == [.raw(.referenceDefinition), .raw(.footnoteDefinition)])
        guard case .text(let text) = document.content(at: 1) else {
            Issue.record("no footnote text")
            return
        }
        document.replaceContent(at: 1, with: .text(text.replacingOccurrences(of: "detail.", with: "details.")))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == "[home]: https://example.com\n[^1]: First note with details.\n[^2]: Second note.\n")
    }

    @Test(arguments: [
        LinkSpec(destination: "u", title: "say \"\u{301}hi\" now"), LinkSpec(destination: "a)\u{301}b"), LinkSpec(destination: "a(\u{301}b"),
        LinkSpec(destination: "<\u{301}a"), LinkSpec(destination: "a \u{301}b"), LinkSpec(destination: "a b>\u{301}c")
    ])
    func aLinksPunctuationBeforeACombiningMarkReadsBack(link: LinkSpec) throws {
        let read = try #require(readingBack("docs", as: .link(link)))
        #expect(read.text == "docs" && read.spans.map(\.style) == [.link(link)])
    }

    @Test(arguments: ["a`\u{301}b", "`\u{301}a", " \u{301}a "])
    func aCodeSpansBacktickOrSpaceBeforeACombiningMarkReadsBack(code: String) throws {
        let read = try #require(readingBack(code, as: .code(backticks: 1)))
        #expect(read.text == code && read.spans.map(\.range) == [0..<code.utf16.count])
    }

    private func readingBack(_ text: String, as style: InlineStyle) -> InlineContent? {
        let content = InlineContent(text: text, spans: [InlineSpan(0..<text.utf16.count, style)])
        let markdown = InlineSerializer(content: content, context: .paragraph, safe: false).markdown()
        guard case .inline(let read) = MarkdownParser.parse(SourceBuffer(markdown + "\n")).content(at: 0) else {
            return nil
        }
        return read
    }

    @Test
    func anAttributesPunctuationBeforeACombiningMarkReadsBack() throws {
        let value = "\"\u{301}<\u{301}&\u{301}\n\u{301}'\u{301}"
        #expect(InlineSerializer.attribute(value) == "&quot;\u{301}&lt;\u{301}&amp;\u{301}&#10;\u{301}'\u{301}")
        var tag = try #require(HTMLTag("<img src='a.png'>"))
        tag.setAttribute("src", to: InlineSerializer.attribute(value))
        #expect(tag.source.hasSuffix("&#39;\u{301}'>"))
        #expect(HTMLTag(tag.source)?.value(of: "src") == value)
    }

    /// Safe mode, which escapes every `!` itself, escapes it once.
    @Test
    func aBangJoinedToALinkStaysText() {
        let link = InlineSpan(4..<8, .link(LinkSpec(destination: "u", title: nil, form: .inline)))
        let bang = InlineContent(text: "New!docs", spans: [link])
        #expect(InlineSerializer(content: bang, context: .paragraph, safe: true).markdown() == "New\\![docs](u)")
        #expect(InlineSerializer(content: bang, context: .paragraph, safe: false).markdown() == "New\\![docs](u)")

        var document = MarkdownParser.parse(SourceBuffer("Wow!\n[a](u) see\n"))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("no paragraph")
            return
        }
        document.replaceContent(at: 0, with: .inline(content.slice(0..<4).appending(content.slice(5..<content.length))))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == "Wow\\![a](u) see\n")
    }

    /// cmark-gfm reads no checkbox in a box in a quote (as Obsidian's checklists are) or with nothing after it.
    @Test
    func boxesThatArentCheckboxesStayAsWritten() {
        var quoted = MarkdownParser.parse(SourceBuffer("> - [ ] one\n> - [ ] two\n"))
        let created = quoted.split(at: DocumentPosition(index: 0, offset: quoted.content(at: 0).length))
        #expect(created == 1)
        quoted.replaceContent(at: 1, with: .inline(InlineContent(text: "new")))
        #expect(String(utf8: MarkdownSerializer.serialize(quoted).bytes).hasSuffix("> - [ ] two\n"))

        var bare = MarkdownParser.parse(SourceBuffer("- [ ] one\n- [ ]\n"))
        bare.split(at: DocumentPosition(index: 0, offset: bare.content(at: 0).length))
        bare.replaceContent(at: 1, with: .inline(InlineContent(text: "new")))
        #expect(String(utf8: MarkdownSerializer.serialize(bare).bytes).hasSuffix("- [ ]\n"))

        var edited = MarkdownParser.parse(SourceBuffer("> - [ ] call home\n"))
        guard case .inline(let content) = edited.content(at: 0) else {
            Issue.record("no paragraph")
            return
        }
        let call = (content.text as NSString).range(of: "call").location + 2
        let typed = content.slice(0..<call).appending(InlineContent(text: "x")).appending(content.slice(call..<content.length))
        edited.replaceContent(at: 0, with: .inline(typed))
        #expect(String(utf8: MarkdownSerializer.serialize(edited).bytes) == "> - [ ] caxll home\n")
    }

    @Test(arguments: zip(["- foo\n\n  [ ] bar\n", "- foo\n\n  [x] bar\n"], ["- \\[ ] bar\n", "- [x\\] bar\n"]))
    func aBoxComingToOpenAnItemStaysText(_ markdown: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.replaceContent(at: 0, with: .inline(.empty))
        document.mergeWithPrevious(at: 1)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == expected)
    }

    @Test
    func aTasksSetextHeadingKeepsItsBytes() {
        var document = MarkdownParser.parse(SourceBuffer("- [ ] \n  [x] Title\n  ===\n"))
        #expect(document.leaves[0].containers.listItem?.task == false)
        document.setTask(true, ofItemAt: 0, around: 0)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "- [x] \n  [x] Title\n  ===\n")
        #expect(!saved.isReparsed)
    }

    /// A definition joined onto the block before (no longer one) unlinks the links to it in the model already, and a
    /// save that leaves the definitions as they were reads nothing again, even where cmark read a title it then
    /// rejected past a definition's line.
    @Test
    func definitionsTheModelMissesReadTheFileAgain() {
        var document = MarkdownParser.parse(SourceBuffer("See [the docs][d] here.\n\nA note.\n\n[d]: /docs\n"))
        let last = document.leaves.count - 1
        #expect(MarkdownSerializer.serialize(document).isReparsed == false)
        var stale = document
        stale.references = ReferenceTable()
        #expect(MarkdownSerializer.serialize(stale).isReparsed)
        document.mergeWithPrevious(at: last)
        #expect(document.content(at: 0).asInline.text == "See [the docs][d] here.")
        #expect(MarkdownSerializer.serialize(document).isReparsed == false)

        var titled = MarkdownParser.parse(SourceBuffer("[c]: /c\n\"Quoted\" text here.\n\nSee [c].\n"))
        let paragraph = titled.leaves.count - 1
        titled.replaceContent(at: paragraph, with: .inline(InlineContent(text: "Seen.")))
        #expect(MarkdownSerializer.serialize(titled).isReparsed == false)
    }

    /// Joined to a line break, it doesn't escape the break's own.
    @Test
    func aTrailingBackslashEscapesNothingAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("C:\\\n\nbar\n"))
        let broken = InlineContent(text: "\u{2028}bar", spans: [InlineSpan(0..<1, .hardBreak(.backslash))])
        document.replaceContent(at: 1, with: .inline(broken))
        document.mergeWithPrevious(at: 1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == "C:\\\\\\\nbar\n")
    }

    @Test(arguments: [
        ("See [`config`](docs.md)\n\n`run` it\n", "See [`config`](docs.md)`run` it\n"),
        ("Use `a`\n\n``b`c`` x\n", "Use ``ab`c`` x\n")
    ])
    func mergedCodeSpansJoinOnlyUnderTheSameStyles(_ markdown: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.mergeWithPrevious(at: 1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(String(utf8: serialized.bytes) == expected)
    }

    /// The check that lets the file link a URL the model doesn't yet never lets it drop one the model links.
    @Test(arguments: [
        ("Notes on the draft, see www.example.com for details.\n", "draft", 0, 0, "["),
        ("Interval 0, 1) is half-open; docs at https://example.com.\n", "0, 1)", 0, 0, "["),
        ("See [the spec] and https://example.com today.\n", "spec]", 4, 1, ""),
        ("Mail me@example.com now\n", "com", 3, 0, "-"),
        ("Mail me@example.com now\n", "com", 3, 0, "_"),
        ("Go to https://example.com now\n", "com", 3, 0, "/docs")
    ])
    func aBareLinkStaysALinkWhateverIsTypedAroundIt(_ markdown: String, at mark: String, plus delta: Int, replacing length: Int, _ typing: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("\(markdown) parsed as no paragraph")
            return
        }
        let offset = (content.text as NSString).range(of: mark).location + delta
        let edited = content.slice(0..<offset).appending(InlineContent(text: typing)).appending(content.slice((offset + length)..<content.length))
        document.replaceContent(at: 0, with: .inline(edited))
        let written = MarkdownSerializer.serialize(document)
        let read = MarkdownParser.parse(SourceBuffer(bytes: written.bytes)).content(at: 0).asInline
        #expect(read.text == edited.text, "\(String(utf8: written.bytes))")
        #expect(Self.linkedTexts(read) == Self.linkedTexts(edited), "\(String(utf8: written.bytes))")
    }

    /// The text each link shows, in order.
    private static func linkedTexts(_ content: InlineContent) -> [String] {
        content.spans.compactMap { span in
            guard case .link = span.style else {
                return nil
            }
            return (content.text as NSString).substring(with: NSRange(location: span.range.lowerBound, length: span.range.count))
        }
    }
}
