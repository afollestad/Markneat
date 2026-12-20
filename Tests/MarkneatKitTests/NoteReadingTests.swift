import Foundation
import Testing

@testable import MarkneatKit

@Suite
struct NoteReadingTests {
    @Test
    func stylesCombineWhereSpansNest() throws {
        let reading = read("**bold _both_** ~~gone~~ `code` <u>under</u>")

        let text = try paragraph(reading.blocks[0])
        #expect(intent(of: "bold", in: text) == .stronglyEmphasized)
        #expect(intent(of: "both", in: text) == [.stronglyEmphasized, .emphasized])
        #expect(intent(of: "gone", in: text) == .strikethrough)
        #expect(intent(of: "code", in: text) == .code)
        #expect(run(of: "under", in: text)?[ReadingUnderline.self] == true)
        #expect(String(text.characters) == "bold both gone code under")
    }

    @Test
    func stylesCombineWhereSpansOverlap() {
        let spans = [InlineSpan(0..<3, .strong(.asterisk)), InlineSpan(2..<5, .strikethrough(.tilde(count: 2)))]
        let content = InlineContent(text: "x y z", spans: spans)

        let text = InlineReader(footnotes: FootnoteNotes()).text(of: content)

        #expect(intent(of: "x", in: text) == .stronglyEmphasized)
        #expect(intent(of: "y", in: text) == [.stronglyEmphasized, .strikethrough])
        #expect(intent(of: "z", in: text) == .strikethrough)
    }

    @Test
    func orderedListsCountFromTheirFirstItemAndBulletsByDepth() {
        let reading = read("3. a\n7. b\n9. c\n\n- d\n  - e\n    - f\n")

        #expect(reading.blocks.map(\.containers) == [
            [.item(.number("3."))],
            [.item(.number("4."))],
            [.item(.number("5."))],
            [.item(.bullet(depth: 0))],
            [.item(nil), .item(.bullet(depth: 1))],
            [.item(nil), .item(nil), .item(.bullet(depth: 2))]
        ])
    }

    @Test
    func aBulletInAnOrderedListSitsOneListDeep() {
        #expect(read("1. a\n   - b\n").blocks.map(\.containers) == [[.item(.number("1."))], [.item(nil), .item(.bullet(depth: 1))]])
    }

    @Test
    func listsReadApartFromTheTextKeepTheirOwnMarkers() {
        let notes = read("1. a\n2. b\n\nText[^n] and[^m]\n\n[^n]: Intro\n\n    1. x\n    2. y\n\n[^m]: Other\n\n    - z\n")
        let html = read("- a\n\n<ol><li>b</li><li>c</li></ol>\n")

        #expect(notes.blocks.suffix(5).map(\.containers) == [
            [.item(.footnote(1))],
            [.item(nil), .item(.number("1."))],
            [.item(nil), .item(.number("2."))],
            [.item(.footnote(2))],
            [.item(nil), .item(.bullet(depth: 0))]
        ])
        #expect(html.blocks.map(\.containers) == [[.item(.bullet(depth: 0))], [.item(.number("1."))], [.item(.number("2."))]])
    }

    @Test
    func blocksReadApartFromTheirItemShowItsMarkerOnce() {
        let html = read("- <div>\n  <p>a</p>\n  <p>b</p>\n  </div>\n- next\n")
        let table = read("T[^n]\n\n[^n]:\n    | a | b |\n    |---|---|\n    | 1 | 2 |\n\n    After\n")
        let noteHTML = read("T[^n]\n\n[^n]: <p>a</p><p>b</p>\n")

        #expect(html.blocks.map(\.containers) == [[.item(.bullet(depth: 0))], [.item(nil)], [.item(.bullet(depth: 0))]])
        #expect(table.blocks.suffix(2).map(\.containers) == [[.item(.footnote(1))], [.item(nil)]])
        #expect(noteHTML.blocks.suffix(2).map(\.containers) == [[.item(.footnote(1))], [.item(nil)]])
    }

    @Test
    func anItemsLaterBlocksOnlyIndent() {
        let reading = read("- [x] done\n- [ ] todo\n\n  more\n\n> quoted\n")

        #expect(reading.blocks.map(\.containers) == [
            [.item(.task(checked: true))],
            [.item(.task(checked: false))],
            [.item(nil)],
            [.quote]
        ])
        #expect(reading.blocks.map(\.leaf) == [0, 1, 2, 3])
    }

    @Test
    func codeCarriesItsLanguagesTokens() {
        let reading = read("```swift\nlet x = 1\n```\n\n```nonesuch\nlet y\n```\n")

        guard case .code(let swift) = reading.blocks[0].content, case .code(let unknown) = reading.blocks[1].content else {
            Issue.record("Expected code blocks")
            return
        }
        #expect(swift.text == "let x = 1")
        #expect(swift.language == "swift")
        #expect(swift.tokens.first == CodeToken(range: NSRange(location: 0, length: 3), kind: .keyword))
        #expect(unknown.language == "nonesuch")
        #expect(unknown.tokens.isEmpty)
    }

    @Test
    func aTableReadsWholeWithoutItsDelimiterRow() {
        let reading = read("| a | b |\n|:-|-:|\n| 1 | **2** |\n| 3 | 4 |\n")

        #expect(reading.blocks.count == 1)
        guard case .table(let table) = reading.blocks[0].content else {
            Issue.record("Expected a table")
            return
        }
        #expect(table.rows.map { $0.map { String($0.characters) } } == [["a", "b"], ["1", "2"], ["3", "4"]])
        #expect(table.alignments == [.left, .right])
        #expect(intent(of: "2", in: table.rows[1][1]) == .stronglyEmphasized)
    }

    @Test
    func imagesStandApartFromTheTextAroundThem() throws {
        let badges = "[![badge](b.svg)](https://x.example) [![c](c.svg)](https://z.example)"
        let reading = read("Before ![alt](img.png) after\n\n\(badges)\n\n- ![a](a.png) text\n")

        #expect(try String(paragraph(reading.blocks[0]).characters) == "Before")
        #expect(image(reading.blocks[1]) == ReadingImage(source: "img.png", alt: "alt", link: nil))
        #expect(try String(paragraph(reading.blocks[2]).characters) == "after")
        #expect(image(reading.blocks[3]) == ReadingImage(source: "b.svg", alt: "badge", link: "https://x.example"))
        #expect(image(reading.blocks[4]) == ReadingImage(source: "c.svg", alt: "c", link: "https://z.example"))
        #expect(reading.blocks[5].containers == [.item(.bullet(depth: 0))])
        #expect(reading.blocks[6].containers == [.item(nil)])
        #expect(reading.blocks.count == 7)
    }

    @Test
    func codeKeepsABlankLastLine() {
        guard case .code(let code) = read("```\nfoo\n\n```\n").blocks[0].content else {
            Issue.record("Expected code")
            return
        }
        #expect(code.text == "foo\n")
    }

    @Test
    func aHeadingsImageStandsApartFromItsText() {
        let reading = read("# ![logo](logo.png) Title\n")

        #expect(image(reading.blocks[0]) == ReadingImage(source: "logo.png", alt: "logo", link: nil))
        guard case .heading(let title, 1) = reading.blocks[1].content else {
            Issue.record("Expected a heading")
            return
        }
        #expect(String(title.characters) == "Title")
    }

    @Test
    func frontMatterTheHeaderCantShowReadsAsYAML() {
        guard case .code(let code) = read("---\n- a\n- b\n---\n\nText\n").blocks[0].content else {
            Issue.record("Expected code")
            return
        }
        #expect(code.text == "---\n- a\n- b\n---")
        #expect(code.language == "yaml")
    }

    @Test
    func frontMatterShowsItsTagsAndFields() {
        let reading = read("---\ntitle: Trip\ntags: [a, b]\n---\n# Hi\n")

        guard case .frontMatter(let frontMatter) = reading.blocks[0].content, case .heading(let heading, 1) = reading.blocks[1].content else {
            Issue.record("Expected front matter and a heading")
            return
        }
        #expect(frontMatter == ReadingFrontMatter(tags: ["a", "b"], fields: [.init(name: "title", value: "Trip")]))
        #expect(String(heading.characters) == "Hi")
    }

    @Test
    func footnotesFollowTheTextNumberedByWhereTheyreFirstNamed() throws {
        let reading = read("Text[^n] more[^m].\n\n[^m]: Em\n[^n]: En\n")

        let text = try paragraph(reading.blocks[0])
        #expect(String(text.characters) == "Text1 more2.")
        #expect(text.runs.compactMap { $0[ReadingFootnote.self] } == [1, 2])
        guard case .divider = reading.blocks[1].content else {
            Issue.record("Expected a divider")
            return
        }
        #expect(try String(paragraph(reading.blocks[2]).characters) == "En")
        #expect(try String(paragraph(reading.blocks[3]).characters) == "Em")
        #expect(reading.blocks[1...].map(\.containers) == [[], [.item(.footnote(1))], [.item(.footnote(2))]])
        #expect(reading.blocks[1...].allSatisfy { $0.leaf == nil })
    }

    @Test
    func aRuleTheTextEndsInPartsItFromTheNotes() {
        let reading = read("Text[^1].\n\n---\n\n[^1]: Note.\n")

        #expect(reading.blocks.filter(\.isDivider).count == 1)
        #expect(reading.blocks.last?.containers == [.item(.footnote(1))])
    }

    @Test
    func aNoteNothingNamesStillShows() throws {
        let reading = read("Next[^1].\n\n[^1]: Ship it.\n[^old]: Old note.\n")

        #expect(try reading.blocks.last.map { String(try paragraph($0).characters) } == "Old note.")
        #expect(reading.blocks.last?.containers == [.item(.footnote(2))])
    }

    @Test
    func aNoteThatSaysNothingYetStillShowsItsNumber() {
        #expect(read("T[^n]\n\n[^n]:\n").blocks.last?.containers == [.item(.footnote(1))])
    }

    @Test
    func anHTMLBlockShowsWhatItStandsForOrItsSource() {
        let reading = read("<p align=\"center\"><img src=\"logo.png\" alt=\"Logo\"></p>\n\n<details><summary>More</summary>Hidden</details>\n")

        #expect(image(reading.blocks[0]) == ReadingImage(source: "logo.png", alt: "Logo", link: nil))
        #expect(reading.blocks[0].alignment == .center)
        #expect(reading.blocks[0].leaf == 0)
        guard case .source(let source) = reading.blocks[1].content else {
            Issue.record("Expected source")
            return
        }
        #expect(source == "<details><summary>More</summary>Hidden</details>")
    }

    @Test(arguments: ["My%20Note copy.md", "100% done.md", "a [b].md#Sec", "Café.md?x=1 2", "https://x.example/a?b=c#d"])
    func aLinksDestinationReadsBackAsWritten(destination: String) throws {
        let reading = read("[x](<\(destination)>)")

        #expect(try run(of: "x", in: paragraph(reading.blocks[0]))?.link.map(NoteReading.destination(of:)) == destination)
    }

    @Test
    func anHTMLBlocksDirectionReachesItsBlocks() {
        #expect(read("<p dir=\"rtl\">שלום</p>\n").blocks.map(\.direction) == [.rightToLeft])
    }

    @Test
    func textWithNoDirectionTakesItsFirstLettersWay() {
        let markdown = [
            "![Tram](tram.png)", "# مرحبا", "- שלום Lisbon\n- 10:30\n-", "12 Lisbon שלום", "<p dir=\"rtl\">Lisbon</p>", "✅",
            "מפה ![Map](map.png) iPhone"
        ]
        let reading = read(markdown.joined(separator: "\n\n") + "\n")

        let leading: [HTMLDisplay.Direction] = [
            .natural, .rightToLeft, .rightToLeft, .rightToLeft, .rightToLeft, .leftToRight, .rightToLeft, .leftToRight
        ]
        #expect(reading.blocks.map(\.direction) == leading + Array(repeating: .rightToLeft, count: 3))
    }

    @Test
    func anEmptyFootnoteTakesTheTextsWay() {
        let reading = read("שלום[^1]\n\n[^1]:\n")

        #expect(reading.blocks.last?.direction == .rightToLeft)
    }

    @Test
    func definitionsShowNothing() throws {
        let reading = read("[ref]: https://x.example\n\nSee [it][ref].\n")

        #expect(reading.blocks.count == 1)
        #expect(try run(of: "it", in: paragraph(reading.blocks[0]))?.link.map(NoteReading.destination(of:)) == "https://x.example")
    }

    @Test
    func anOutlinesHeadingFindsItsBlock() {
        let document = MarkdownParser.parse(SourceBuffer("Intro\n\n## Second\n\nText\n"))
        let reading = NoteReading(document)
        let heading = DocumentOutline.headings(of: document)[0]

        #expect(reading.block(showing: heading.leaf)?.id == 1)
    }

    private func read(_ markdown: String) -> NoteReading {
        NoteReading(MarkdownParser.parse(SourceBuffer(markdown)))
    }

    private func paragraph(_ block: ReadingBlock) throws -> AttributedString {
        guard case .paragraph(let text) = block.content else {
            throw ReadingMismatch()
        }
        return text
    }

    private func image(_ block: ReadingBlock) -> ReadingImage? {
        guard case .image(let image) = block.content else {
            return nil
        }
        return image
    }

    private func run(of text: String, in string: AttributedString) -> AttributedString.Runs.Run? {
        string.runs.first { String(string[$0.range].characters).trimmingCharacters(in: .whitespaces) == text }
    }

    private func intent(of text: String, in string: AttributedString) -> InlinePresentationIntent? {
        run(of: text, in: string)?.inlinePresentationIntent
    }
}

private struct ReadingMismatch: Error {}
