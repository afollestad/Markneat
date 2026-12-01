import Foundation
import Testing

@testable import MarkneatKit

/// Blank lines a save writes for an editing state (an empty item under a paragraph, an empty paragraph between items),
/// gone once the state ends, so the list reads as tight as the model says.
extension DocumentEditTests {
    /// A nested item made empty (Return then Tab, emptied, or Return at its start) gets a blank line under the paragraph
    /// above, where its bare marker would underline it; saved so and typed into, it drops that line again.
    @Test(arguments: [
        ("- a\n- b\n- d\n", "tab", "- a\n- b\n  - c\n- d\n"),
        ("1. a\n2. b\n3. d\n", "tab", "1. a\n2. b\n   1. c\n3. d\n"),
        ("- a\n  - x\n  - y\n- d\n", "emptied", "- a\n  - c\n  - y\n- d\n"),
        ("- a\n  - x\n- d\n", "return", "- a\n  - c\n  - x\n- d\n")
    ])
    func aNestedItemTypedIntoAfterASaveTakesNoBlankLine(source: String, made: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        switch made {
        case "tab":
            _ = document.split(at: DocumentPosition(index: 1, offset: 1))
            let indented = document.indentItem(at: 2)
            #expect(indented)
        case "emptied":
            let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
            #expect(emptied)
        default:
            _ = document.split(at: DocumentPosition(index: 1, offset: 0))
        }
        let empty = MarkdownSerializer.serialize(document)
        #expect(String(utf8: empty.bytes).contains("\n\n"))
        document = empty.document
        let leaf = made == "tab" ? 2 : 1
        let typed = document.replaceText(in: 0..<document.content(at: leaf).length, ofLeaf: leaf, with: "c")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Return twice in a list leaves an empty paragraph, written as blank lines; saved so, Backspace in it puts the
    /// list back as it was, tight.
    @Test(arguments: [
        ("- a\n- b\n- c\n", 0),
        ("1. a\n2. b\n3. c\n", 0),
        ("> - a\n> - b\n> - c\n", 0),
        ("- a\r\n- b\r\n- c\r\n", 0),
        ("- x\n  - a\n  - b\n- y\n", 1)
    ])
    func anEmptyParagraphBackspacedAwayAfterASaveLeavesTheListTight(source: String, item: Int) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.split(at: DocumentPosition(index: item, offset: 1))
        let exited = document.exitContainer(at: item + 1)
        #expect(exited)
        document = MarkdownSerializer.serialize(document).document
        let merged = document.mergeWithPrevious(at: item + 1)
        #expect(merged != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == source)
        #expect(!serialized.isReparsed)
    }

    /// A quote made of a block right above another quote in a tight item gets a blank line between them; the quote taken
    /// off again after a save, the blank line goes too.
    @Test
    func aQuoteTakenOffAfterASaveLeavesNoBlankLine() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  > q\n- c\n"))
        _ = document.apply(.quote, to: 0..<1)
        let quoted = MarkdownSerializer.serialize(document)
        #expect(String(utf8: quoted.bytes) == "- > a\n\n  > q\n- c\n")
        document = quoted.document
        _ = document.apply(.quote, to: 0..<1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- a\n  > q\n- c\n")
        #expect(!serialized.isReparsed)
    }

    /// `> ` typed at the start of a paragraph right above a quote makes a quote of its own, as Format ▸ Quote does: a
    /// blank line keeps the quote after it from reading as more of it. So does `> ` typed again where Backspace took a
    /// quote's first block out of it and a save wrote the two tight.
    @Test(arguments: [
        ("b\n> q\n", false, "> b\n\n> q\n"),
        ("- a\n- b\n  > q\n- c\n", false, "- a\n- > b\n\n  > q\n- c\n"),
        ("- > q\n  >\n  > r\n- b\n", true, "- > q\n\n  > r\n- b\n")
    ])
    func aQuoteTypedAboveAnotherStaysApart(_ markdown: String, unwrappedFirst: Bool, _ expected: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        if unwrappedFirst {
            _ = document.unwrapStart(at: 0)
            document = MarkdownSerializer.serialize(document).document
        }
        let leaf = try #require((0..<document.leaves.count).first { document.content(at: $0).asText.hasPrefix(unwrappedFirst ? "q" : "b") })
        _ = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "> ")
        document.apply(.quote, length: 2, at: leaf)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A paragraph above a list, made an item, joins the list as its first item: the blank line that parted them goes,
    /// though the list's own items are written as they were.
    @Test(arguments: [
        ("a\n\n- b\n- c\n", BlockStyle.bulletedList, "- a\n- b\n- c\n"),
        ("a\n\n1. b\n2. c\n", .numberedList, "1. a\n2. b\n3. c\n"),
        // In a quote, its blank lines carry its `>`, which the two blocks share.
        ("> a\n>\n> - b\n> - c\n", .bulletedList, "> - a\n> - b\n> - c\n"),
        ("> a\n>\n>\n> - b\n> - c\n", .bulletedList, "> - a\n> - b\n> - c\n")
    ])
    func aParagraphMadeAnItemOfTheListBelowLeavesItTight(source: String, style: BlockStyle, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.apply(style, to: 0..<1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A quote's own blank `>` line, closing it or opening it in a tight item, loosens nothing and keeps the quote apart
    /// from the text after it: it stays while the block after is written as it was (a style on the quote's text and back,
    /// typing before it), and goes only where that block is rewritten, which would otherwise make it a bare blank line.
    @Test
    func aQuotesOwnBlankLineStaysBeforeABlockWrittenAsItWas() {
        var styled = MarkdownParser.parse(SourceBuffer("- a\n  > q\n  >\n  p\n- b\n"))
        _ = styled.apply(.heading(2), to: 1..<2)
        let heading = MarkdownSerializer.serialize(styled)
        #expect(String(utf8: heading.bytes) == "- a\n  > ## q\n  >\n  p\n- b\n")
        styled = heading.document
        _ = styled.apply(.paragraph, to: 1..<2)
        let back = MarkdownSerializer.serialize(styled)
        #expect(String(utf8: back.bytes) == "- a\n  > q\n  >\n  p\n- b\n")
        #expect(!back.isReparsed)

        let typed = [
            ("- a\n  >\n  > b\n- c\n", 0, "- za\n  >\n  > b\n- c\n"),
            ("- > a\n  >\n  ---\n- b\n", 0, "- > za\n  >\n  ---\n- b\n"),
            ("- a\n  >\n  > b\n- c\n", 1, "- a\n  > zb\n- c\n"),
            ("* a\n  > b\n  >\n* c\n", 2, "* a\n  > b\n* zc\n")
        ]
        for (source, leaf, expected) in typed {
            var document = MarkdownParser.parse(SourceBuffer(source))
            _ = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "z")
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == expected)
            #expect(!serialized.isReparsed)
        }
    }

    /// An empty paragraph left above a block that can't follow text directly (a `---` divider, an ordered item past 1)
    /// keeps the separator before that block, saved while empty, so text typed into it stays apart from the block.
    @Test
    func anEmptyParagraphTypedIntoAfterASaveStaysApartFromTheBlockBelow() {
        var divided = MarkdownParser.parse(SourceBuffer("- > a\n  >\n  ---\n- b\n"))
        _ = divided.split(at: DocumentPosition(index: 0, offset: 1))
        _ = divided.exitContainer(at: 1)
        divided = MarkdownSerializer.serialize(divided).document
        _ = divided.replaceText(in: 0..<0, ofLeaf: 1, with: "z")
        let typed = MarkdownSerializer.serialize(divided)
        #expect(String(utf8: typed.bytes) == "- > a\n\n  z\n\n  ---\n- b\n")
        #expect(!typed.isReparsed)

        var numbered = MarkdownParser.parse(SourceBuffer("- a\n  ***\n\n  2. x\n- b\n"))
        _ = numbered.insertParagraph(after: 1)
        numbered = MarkdownSerializer.serialize(numbered).document
        _ = numbered.replaceText(in: 0..<0, ofLeaf: 2, with: "z")
        let written = MarkdownSerializer.serialize(numbered)
        #expect(String(utf8: written.bytes) == "- a\n  ***\n  z\n\n  2. x\n- b\n")
        #expect(!written.isReparsed)
    }

    /// The blank lines that stay: a loose list's, an empty item's under a paragraph while it's still empty, a quote's
    /// inside an item, those between blocks nobody changed, and a divider's (cmark-gfm reads a list tight past it),
    /// edited beside or not.
    @Test
    func blankLinesTheFileNeedsOrNobodyChangedStay() {
        var loose = MarkdownParser.parse(SourceBuffer("- b\n\n  - c\n- d\n"))
        _ = loose.replaceText(in: 0..<0, ofLeaf: 1, with: "z")
        _ = loose.replaceText(in: 0..<0, ofLeaf: 0, with: "z")
        #expect(written(loose) == "- zb\n\n  - zc\n- d\n")

        var stillEmpty = MarkdownParser.parse(SourceBuffer("- a\n- b\n- d\n"))
        _ = stillEmpty.split(at: DocumentPosition(index: 1, offset: 1))
        _ = stillEmpty.indentItem(at: 2)
        stillEmpty = MarkdownSerializer.serialize(stillEmpty).document
        _ = stillEmpty.replaceText(in: 1..<1, ofLeaf: 1, with: "z")
        #expect(written(stillEmpty) == "- a\n- bz\n\n  -\n- d\n")

        for leaf in [0, 1] {
            var quoted = MarkdownParser.parse(SourceBuffer("- > a\n  >\n  > - b\n- c\n"))
            _ = quoted.replaceText(in: 0..<0, ofLeaf: leaf, with: "z")
            #expect(written(quoted) == (leaf == 0 ? "- > za\n  >\n  > - b\n- c\n" : "- > a\n  >\n  > - zb\n- c\n"))
        }

        var untouched = MarkdownParser.parse(SourceBuffer("- ***\n\n- b\n\npara\n"))
        _ = untouched.replaceText(in: 0..<0, ofLeaf: 2, with: "z")
        #expect(written(untouched) == "- ***\n\n- b\n\nzpara\n")

        // An HTML block that runs to a blank line keeps the one parting it from a nested item typed into after a save.
        var html = MarkdownParser.parse(SourceBuffer("- <div>\n  x\n  </div>\n- b\n- c\n"))
        _ = html.indentItem(at: 1)
        html = MarkdownSerializer.serialize(html).document
        _ = html.replaceText(in: 0..<0, ofLeaf: 1, with: "z")
        #expect(written(html) == "- <div>\n  x\n  </div>\n\n  - zb\n- c\n")

        // An empty line Backspace left in an item, saved, stays as written while another item is typed into.
        var transient = MarkdownParser.parse(SourceBuffer("- a\n  - child\n- b\n"))
        _ = transient.split(at: DocumentPosition(index: 1, offset: 5))
        _ = transient.unwrapStart(at: 2)
        transient = MarkdownSerializer.serialize(transient).document
        _ = transient.replaceText(in: 0..<0, ofLeaf: 0, with: "z")
        #expect(written(transient) == "- za\n  - child\n\n\n- b\n")

        // After a divider, too, where it's the next item that changes: cmark-gfm doesn't count those lines.
        var divided = MarkdownParser.parse(SourceBuffer("- a\n  ***\n\n- b\n- c\n"))
        _ = divided.replaceText(in: 0..<0, ofLeaf: 2, with: "z")
        #expect(written(divided) == "- a\n  ***\n\n- zb\n- c\n")

        // Code emptied in an item a paste left tight is written fenced after the blank line its indented form needed:
        // saved, it keeps that line while another item is typed into.
        var pasted = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = pasted.split(at: DocumentPosition(index: 1, offset: 1))
        _ = pasted.paste(DocumentFragment(markdown: "- item:\n\n      code\n"), at: DocumentPosition(index: 2, offset: 0))
        pasted = MarkdownSerializer.serialize(pasted).document
        _ = pasted.replaceText(in: 0..<4, ofLeaf: 3, with: "")
        pasted = MarkdownSerializer.serialize(pasted).document
        _ = pasted.replaceText(in: 0..<0, ofLeaf: 0, with: "z")
        #expect(written(pasted) == "- za\n- b\n- item:\n\n  ```\n  ```\n")
    }
}
