import Foundation
import Testing

@testable import MarkneatKit

/// Link reference definitions follow edits to them: links elsewhere resolve through them as edited, and a save writes
/// them without parsing the file again.
extension DocumentEditTests {
    /// An edit to a definition's destination, title, or label links the paragraph naming it as the file then reads it,
    /// down to the length it shows, and the save keeps the document's blocks.
    @Test(arguments: [
        ("/url", "/other", "See a and foo.", ReferenceTable.Definition(destination: "/other", title: "t"), "[foo]: /other \"t\""),
        ("\"t\"", "\"new\"", "See a and foo.", ReferenceTable.Definition(destination: "/url", title: "new"), "[foo]: /url \"new\""),
        ("foo", "bar", "See [a][foo] and [foo].", nil, "[bar]: /url \"t\"")
    ])
    func aDefinitionEditedRelinksWhatNamesIt(old: String, new: String, shown: String, link: ReferenceTable.Definition?, written: String) throws {
        let source = "[foo]: /url \"t\"\n\nSee [a][foo] and [foo].\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        let range = try #require(source.range(of: old))
        let start = source.utf16.distance(from: source.startIndex, to: range.lowerBound)
        let replaced = document.replaceText(in: start..<(start + old.utf16.count), ofLeaf: 0, with: new)
        #expect(replaced)
        let content = document.content(at: 1).asInline
        #expect(content.text == shown)
        #expect(document.leaves[1].summary.displayLength == shown.utf16.count)
        let links = content.spans.compactMap { span -> ReferenceTable.Definition? in
            if case .link(let link) = span.style {
                return ReferenceTable.Definition(destination: link.destination, title: link.title)
            }
            return nil
        }
        #expect(links == (link.map { [$0, $0] } ?? []))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == written + "\n\nSee [a][foo] and [foo].\n")
        #expect(!serialized.isReparsed)
    }

    /// A paragraph edited since the last save holds its links as resolved then: an edit to their definition after it
    /// still reaches them, and the save writes them as they were written.
    @Test(arguments: [
        (7..<11, "/new", LinkSpec(destination: "/new", title: "t", form: .reference(label: "foo")), "[foo]: /new \"t\""),
        (13..<14, "u", LinkSpec(destination: "/url", title: "u", form: .reference(label: "foo")), "[foo]: /url \"u\"")
    ])
    func aDefinitionEditedAfterItsLinkRelinksIt(range: Range<Int>, typed: String, link: LinkSpec, written: String) {
        var document = MarkdownParser.parse(SourceBuffer("[foo]: /url \"t\"\n\nSee [a][foo].\n"))
        let edited = document.replaceText(in: 0..<3, ofLeaf: 1, with: "Look at")
        let retyped = document.replaceText(in: range, ofLeaf: 0, with: typed)
        #expect(edited && retyped)
        #expect(document.content(at: 1).asInline.spans.first?.style == .link(link))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == written + "\n\nLook at [a][foo].\n")
        #expect(!serialized.isReparsed)
    }

    /// A reference image in a paragraph edited since the last save follows an edit to its definition too, and is
    /// written as it was, also at the paragraph's end, past spaces the line ends with.
    @Test(arguments: [("A ![x][i] b.", "The ![x][i] b."), ("A ![x][i]  ", "The ![x][i]")])
    func aDefinitionEditedAfterItsImageRelinksIt(paragraph: String, written: String) {
        var document = MarkdownParser.parse(SourceBuffer("[i]: /old.png\n\n\(paragraph)\n\nSee ![y][i].\n"))
        let edited = document.replaceText(in: 0..<1, ofLeaf: 1, with: "The")
        let retyped = document.replaceText(in: 6..<9, ofLeaf: 0, with: "new")
        #expect(edited && retyped)
        let image = document.content(at: 1).asInline.spans.first { if case .image = $0.style { true } else { false } }
        #expect(image?.style == .image(ImageSpec(source: "/new.png", alt: "x")))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "[i]: /new.png\n\n\(written)\n\nSee ![y][i].\n")
        #expect(!serialized.isReparsed)
    }

    /// A link in a paragraph edited since the last save keeps its destination when its definition goes, written inline,
    /// with the rest of the paragraph as it was.
    @Test
    func aDefinitionDeletedAfterItsLinkWritesItInline() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[foo]: /url\n\nSee [a][foo] and *em* here.\n"))
        let edited = document.replaceText(in: 0..<3, ofLeaf: 2, with: "Look at")
        #expect(edited)
        document.delete(1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "Intro.\n\nLook at [a](/url) and *em* here.\n")
        #expect(!serialized.isReparsed)
    }

    /// A link joined onto another block by a delete that takes its definition with it is written inline, with the rest
    /// of the block as it was.
    @Test
    func aLinkJoinedPastItsDeletedDefinitionWritesItInline() {
        var document = MarkdownParser.parse(SourceBuffer("Intro text here.\n\n[foo]: /url\n\nMore [a][foo] end.\n"))
        _ = document.delete(from: DocumentPosition(index: 0, offset: 5), to: DocumentPosition(index: 2, offset: 5))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "Intro[a](/url) end.\n")
        #expect(!serialized.isReparsed)
    }

    /// A label retyped before the save, undefined for a moment, leaves a link naming it a reference, though the link's
    /// text was edited, so it's written afresh rather than as it was.
    @Test
    func aLabelRetypedKeepsItsLinksReferences() {
        var document = MarkdownParser.parse(SourceBuffer("[foo]: /url\n\nSee [ab][foo].\n"))
        let edited = document.replaceText(in: 5..<5, ofLeaf: 1, with: "x")
        let cut = document.replaceText(in: 3..<4, ofLeaf: 0, with: "")
        #expect(edited && cut)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "[fo]: /url\n\nSee [axb](/url).\n")
        let retyped = document.replaceText(in: 3..<3, ofLeaf: 0, with: "o")
        #expect(retyped)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "[foo]: /url\n\nSee [axb][foo].\n")
        #expect(!serialized.isReparsed)
    }

    /// A label retyped to one a paragraph names links it as a fresh read of the file does, however the paragraph spells
    /// it: in other cases, over a line a quote's prefix starts, or in letters that fold to the label's (the Kelvin sign
    /// to `k`, `ſ` to `s`), which only reading the paragraph can tell.
    @Test(arguments: [
        ("fob", "foo", "See [FOO] here."),
        ("fob", "foo", "See [fOo] and [x] here."),
        ("foo baz", "foo bar", "> See [Foo\n> Bar] here."),
        ("j", "k", "See [\u{212A}] here."),
        ("t", "s", "See [\u{17F}] here.")
    ])
    func aLabelRetypedLinksWhatSpellsIt(old: String, new: String, paragraph: String) throws {
        var document = MarkdownParser.parse(SourceBuffer("[\(old)]: /url\n\n\(paragraph)\n"))
        let replaced = document.replaceText(in: 1..<(1 + old.utf16.count), ofLeaf: 0, with: new)
        #expect(replaced)
        let read = MarkdownParser.parse(SourceBuffer("[\(new)]: /url\n\n\(paragraph)\n"))
        let last = try #require(read.leaves.indices.last)
        #expect(document.leaves.count == read.leaves.count)
        #expect(document.leaves[last].summary == read.leaves[last].summary)
        #expect(document.displayText(at: last) == read.displayText(at: last))
        #expect(document.displayText(at: last) != MarkdownParser.parse(SourceBuffer("[\(old)]: /url\n\n\(paragraph)\n")).displayText(at: last))
    }

    /// More labels undefined at once than are looked for word by word (`LabelWords.maximumLabels`) unlink what named
    /// them all the same, read leaf by leaf.
    @Test
    func manyDefinitionsDeletedAtOnceUnlinkWhatNamedThem() {
        let count = LabelWords.maximumLabels + 1
        let definitions = (0..<count).map { "[d\($0)]: /u\($0)" }.joined(separator: "\n")
        let paragraphs = (0..<count).map { "See [D\($0)] here." }.joined(separator: "\n\n")
        var document = MarkdownParser.parse(SourceBuffer(definitions + "\n\n" + paragraphs + "\n"))
        let first = document.leaves.count - count
        document.delete(0..<first)
        let read = MarkdownParser.parse(SourceBuffer(paragraphs + "\n"))
        #expect(document.references.definitions.isEmpty)
        #expect((0..<count).allSatisfy { document.displayText(at: $0) == read.displayText(at: $0) })
        #expect((0..<count).allSatisfy { document.leaves[$0].summary == read.leaves[$0].summary })
    }

    /// Edits made in `readingDefinitionsOnce(_:)` resolve links through the definitions as they were before it, and the
    /// read after it brings what they edited up to date, so Replace All reads a file's definitions once, not a match.
    @Test
    func definitionsReadOnceAfterTheirEdits() {
        let source = MarkdownParser.parse(SourceBuffer("[foo]: http://a.example\n\nSee [x][foo] and [bar].\n\n[baz]: /u\n"))
        func edit(_ document: inout MarkdownDocument) -> ([Bool], ReferenceTable) {
            let replaced = [
                document.replaceText(in: 0..<3, ofLeaf: 1, with: "Look at"),
                document.replaceText(in: 7..<11, ofLeaf: 0, with: "https"),
                document.replaceText(in: 1..<4, ofLeaf: 2, with: "bar")
            ]
            return (replaced, document.references)
        }
        var document = source
        let during = document.readingDefinitionsOnce(edit)
        var oneByOne = source
        _ = edit(&oneByOne)
        #expect(during.0 == [true, true, true])
        #expect(during.1.definition(for: "foo")?.destination == "http://a.example")
        #expect(during.1.definition(for: "bar") == nil)
        #expect(document.references.definition(for: "foo")?.destination == "https://a.example")
        #expect(document.references.definition(for: "bar")?.destination == "/u")
        let link = LinkSpec(destination: "https://a.example", form: .reference(label: "foo"))
        #expect(document.content(at: 1).asInline.spans.first?.style == .link(link))
        // As the same edits made one by one, each reading the definitions again.
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.bytes == MarkdownSerializer.serialize(oneByOne).bytes)
        #expect(!serialized.isReparsed)
    }

    /// A definition deleted with the blocks around it unlinks what named it.
    @Test
    func aDefinitionDeletedUnlinksWhatNamedIt() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n[foo]: /url\n\nMore\n\nSee [foo].\n"))
        _ = document.delete(from: DocumentPosition(index: 0, offset: 5), to: DocumentPosition(index: 2, offset: 0))
        #expect(document.references.definition(for: "foo") == nil)
        #expect(document.content(at: 1).asInline.text == "See [foo].")
        #expect(document.leaves[1].summary.displayLength == 10)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "IntroMore\n\nSee [foo].\n")
        #expect(!serialized.isReparsed)
    }

    /// A footnote's `^` taken out makes it a link's definition, as the file reads it, and typed back in makes it a
    /// footnote again, which defines no link.
    @Test
    func aFootnoteEditedIntoADefinitionLinks() {
        var document = MarkdownParser.parse(SourceBuffer("[^1]: note\n\nSee [1].\n"))
        #expect(document.leaves[0].kind == .raw(.footnoteDefinition))
        let removed = document.replaceText(in: 1..<2, ofLeaf: 0, with: "")
        #expect(removed)
        #expect(document.leaves[0].kind == .raw(.referenceDefinition))
        #expect(document.content(at: 1).asInline.text == "See 1.")
        var serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "[1]: note\n\nSee [1].\n")
        #expect(!serialized.isReparsed)
        document = serialized.document
        let restored = document.replaceText(in: 1..<1, ofLeaf: 0, with: "^")
        #expect(restored)
        #expect(document.leaves[0].kind == .raw(.footnoteDefinition))
        #expect(document.content(at: 1).asInline.text == "See [1].")
        serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
    }

    /// A definition moved above another of the same label takes over its links: the first definition wins.
    @Test(arguments: [true, false])
    func aDefinitionMovedFirstWins(asUnit: Bool) {
        var document = MarkdownParser.parse(SourceBuffer("[a]: /one\n\n[a]: /two\n\nSee [a].\n"))
        if asUnit {
            document.move(document.moveUnit(at: 1), to: 0, in: [])
        } else {
            document.move(1..<2, to: 0, replacingFrames: 0, with: ContainerPath([]))
        }
        #expect(document.references.definition(for: "a")?.destination == "/two")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "[a]: /two\n\n[a]: /one\n\nSee [a].\n")
        #expect(!serialized.isReparsed)
    }

    /// A definition made another kind of block defines nothing anymore.
    @Test
    func aDefinitionMadeAParagraphUnlinks() {
        var document = MarkdownParser.parse(SourceBuffer("[foo]: /url\n\nSee [foo].\n"))
        document.changeKind(at: 0, to: .paragraph)
        #expect(document.references.definition(for: "foo") == nil)
        #expect(!MarkdownSerializer.serialize(document).isReparsed)
    }

    /// A definition's later lines, indented, read without their indentation, as saving reads them back.
    @Test
    func aDefinitionsIndentedLinesReadAsSaved() {
        var document = MarkdownParser.parse(SourceBuffer("[foo]:\n   /url\n   \"t\"\n\nSee [foo].\n"))
        let typed = document.replaceText(in: 14..<14, ofLeaf: 0, with: "s")
        #expect(typed)
        #expect(document.references.definition(for: "foo")?.destination == "/urls")
        #expect(!MarkdownSerializer.serialize(document).isReparsed)
    }

    /// A copy carries the definitions its links name, which its Markdown holds only if they were copied too: pasted with
    /// them, a reference link is the link it was, written as a reference where the document defines its label alike,
    /// into text or a table cell.
    @Test
    func aCopiedReferenceLinkPastesThroughTheDefinitionsItCarries() throws {
        var document = MarkdownParser.parse(SourceBuffer("See [a][foo] here.\n\n[foo]: /u\n\n| h |\n| - |\n| x |\n\nNext.\n"))
        let carried = Self.carried(document, leaf: 0)
        #expect(carried.definitions == "[foo]: /u\n")
        document.paste(carried.fragment, at: DocumentPosition(index: 5, offset: 0))
        document.paste(carried.fragment, inRowAt: 4, from: 0, to: 0)
        let serialized = MarkdownSerializer.serialize(document)
        let expected = "See [a][foo] here.\n\n[foo]: /u\n\n| h |\n| - |\n| See [a][foo] here.x |\n\nSee [a][foo] here.Next.\n"
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// In another document, a reference link keeps the destination and title it had, written inline where that document
    /// defines its label otherwise; brackets that were text, naming no definition, stay text where the document defines their label.
    @Test(arguments: [
        ("See [a][foo] here.\n\n[foo]: /u\n", "/u", "See [a](/u) here.\n\nIntro.\n\n[foo]: /b\n\n[1]: /cite\n"),
        ("See [a][foo] here.\n\n[foo]: /b \"t\"\n", "/b", "See [a](/b \"t\") here.\n\nIntro.\n\n[foo]: /b\n\n[1]: /cite\n"),
        ("Notes say [1] here.\n", nil, "Notes say \\[1\\] here\\.\n\nIntro.\n\n[foo]: /b\n\n[1]: /cite\n")
    ])
    func aCopyPastedIntoAnotherDocumentKeepsItsLinks(source: String, destination: String?, expected: String) throws {
        let carried = Self.carried(MarkdownParser.parse(SourceBuffer(source)), leaf: 0)
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[foo]: /b\n\n[1]: /cite\n"))
        // Into an empty paragraph, as a paste over selected blocks goes.
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: 0, containers: .root)
        document.paste(carried.fragment, at: DocumentPosition(index: 0, offset: 0))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        let pasted = try #require(document.content(at: 0).inline)
        #expect(pasted.spans.compactMap { span -> String? in
            if case .link(let link) = span.style { link.destination } else { nil }
        } == [destination].compactMap { $0 })
    }

    /// The definitions a copy carries come first in the fragment, as they're the ones its links read in the document
    /// they came from: a later definition of the same label copied with them doesn't take them over there. (Pasted, that
    /// definition lands in the document, whose own reading of the label the links then follow.)
    @Test
    func aCopysCarriedDefinitionsComeBeforeItsOwn() throws {
        let document = MarkdownParser.parse(SourceBuffer("[foo]: /a\n\n[x][foo]\n\n[foo]: /b\n"))
        let copied = document.fragment(blocks: 1..<3)
        let markdown = copied.markdown
        let fragment = DocumentFragment(markdown: String(utf8: markdown), definitions: copied.linkDefinitions(in: markdown))
        let link = try #require(fragment.document.content(at: 0).inline?.spans.first)
        #expect(link.style == .link(LinkSpec(destination: "/a", form: .reference(label: "foo"))))
    }

    /// A definition with a line after it that cmark scans as a title and then rejects still names the link written as a
    /// reference: its links read the definition alone, without that title.
    @Test
    func aDefinitionsRejectedTitleKeepsItsLinksReferences() {
        var document = MarkdownParser.parse(SourceBuffer("[c]: /c\n\"Quoted\" text here.\n\nSee [the docs][c] now.\n"))
        let typed = document.replaceText(in: 6..<6, ofLeaf: 2, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasSuffix("See [thxe docs][c] now.\n"))
        #expect(!serialized.isReparsed)
    }

    /// Text on a line without its item's indentation that a leaf starts on (after the definitions it continued, or a
    /// table's header row) keeps the start its item's marker columns would cover, as shown and as typed into and saved,
    /// and is written in the item afresh, which holds wherever it moves.
    @Test(arguments: [
        ("1. [z]: /w\nplain\n", 1, "plain", "1. [z]: /w\n   Qplain\n"),
        ("- [ ] [z]: /w\nplain\n", 1, "plain", "- [ ] [z]: /w\n  Qplain\n"),
        ("- - [z]: /w\n  plain\n", 1, "plain", "- - [z]: /w\n    Qplain\n"),
        ("100. [z]: /w\n    10. plain\n", 1, "10. plain", "100. [z]: /w\n     Q10. plain\n"),
        ("- text\nab | cd\n  --- | ---\n", 1, "ab\tcd", "- text\n  | Qab | cd |\n  --- | ---\n")
    ])
    func textOnALazyFirstLineKeepsItsStart(source: String, leaf: Int, shown: String, typed: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.displayText(at: leaf) == shown)
        let typedAtStart = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "Q")
        #expect(typedAtStart)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == typed)
        #expect(!serialized.isReparsed)
    }

    /// A leaf whose first line is lazy, moved, is written with its containers' prefixes and without that line's own
    /// indent, so it stays in them.
    @Test(arguments: [
        ("- [z]: /w\nplain\n\n  more\n", 1, "- [z]: /w\n\n  more\n\n  plain\n"),
        ("1. a\n2. [z]: /w\nplain\n\n   more\n", 2, "1. a\n2. [z]: /w\n\n   more\n\n   plain\n"),
        ("> [z]: /w\n    plain\n>\n> more\n", 1, "> [z]: /w\n>\n> more\n>\n> plain\n"),
        ("-    [z]: /w\n    plain\n\n     more\n", 1, "-    [z]: /w\n\n     more\n\n     plain\n"),
        ("> text\n    ab | cd\n> --- | ---\n>\n> more\n", 1, "> text\n>\n> more\n>\n> ab | cd\n> --- | ---\n")
    ])
    func aLeafOnALazyLineMovesWithItsContainers(source: String, leaf: Int, moved: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let unit = document.moveUnit(at: leaf)
        let step = try #require(document.step(unit, down: true))
        document.move(unit, to: step.slot, in: step.parent)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == moved)
        #expect(!serialized.isReparsed)
    }

    /// Leaf `leaf` of `document` copied whole, as the pasteboard carries it: its Markdown, read with the definitions its
    /// links name.
    private static func carried(_ document: MarkdownDocument, leaf: Int) -> (fragment: DocumentFragment, definitions: String) {
        let end = DocumentPosition(index: leaf, offset: document.content(at: leaf).length)
        let copied = document.fragment(from: DocumentPosition(index: leaf, offset: 0), to: end)
        let markdown = copied.markdown
        let definitions = copied.linkDefinitions(in: markdown)
        return (DocumentFragment(markdown: String(utf8: markdown), definitions: definitions), definitions)
    }
}
