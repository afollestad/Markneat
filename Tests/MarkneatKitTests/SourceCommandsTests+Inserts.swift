import Foundation
import Testing

@testable import MarkneatKit

extension SourceCommandsTests {
    @Test(arguments: [
        ("‸", InsertCommand.divider, "---\n‸"),
        ("Para‸graph\nmore\n\nNext", .divider, "Paragraph\nmore\n\n---\n‸\n\nNext"),
        ("Text\n‸\nNext", .codeBlock, "Text\n\n```\n‸\n```\n\nNext"),
        ("- it‸em", .codeBlock, "- item\n\n  ```\n  ‸\n  ```"),
        ("> quo‸te", .quote, "> quote\n>\n> > ‸"),
        ("‸", .taskList, "- [ ] ‸"),
        ("- ‸", .taskList, "- [ ] ‸"),
        ("- one\n- two‸\n- three", .taskList, "- one\n- two\n  - [ ] ‸\n- three"),
        ("Roses,\\‸\nViolets", .link, "Roses,[‸]()\\\nViolets"),
        ("## Heading two ⟨##⟩", .link, "## Heading two[‸]() ##"),
        ("| x |\n| - |\n| c |‸", .link, "| x |\n| - |\n| c [‸]()|"),
        ("‸", .table, "| ‸ |  |  |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |"),
        ("‸", .link, "[‸]()"),
        ("a ⟨site⟩ b", .link, "a [site](‸) b"),
        ("a ⟨https://x.y⟩ b", .link, "a [‸](https://x.y) b"),
        ("a [site](ht‸tp://x) b", .link, "a [site](⟨http://x⟩) b"),
        ("[a](ht‸tp://x \"t\")", .link, "[a](⟨http://x⟩ \"t\")"),
        ("⟨Hello world\n⟩Next", .link, "[Hello world](‸)\nNext"),
        ("⟨- item\n⟩- two", .link, "- [item](‸)\n- two"),
        ("‸> quoted", .link, "> [‸]()quoted"),
        ("A\n⟨\n⟩B", .link, "A\n[‸]()\nB"),
        ("- first\n  sec‸ond", .codeBlock, "- first\n  second\n\n  ```\n  ‸\n  ```"),
        ("- a\n- ‸", .divider, "- a\n- ***\n  ‸"),
        ("- > Quote\n\n  Note‸", .divider, "- > Quote\n\n  Note\n\n  ---\n  ‸"),
        ("- a\n  > q\n\n    Note‸", .divider, "- a\n  > q\n\n    Note\n\n  ---\n  ‸"),
        ("1. > Tip: x\n\n   Then run it‸", .codeBlock, "1. > Tip: x\n\n   Then run it\n\n   ```\n   ‸\n   ```"),
        ("```\nco‸de\n```", .divider, "```\ncode\n```\n\n---\n‸"),
        ("```\nco‸de\n```", .taskList, "```\ncode\n```\n\n- [ ] ‸"),
        ("Para\n\n    co‸de", .divider, "Para\n\n    code\n\n---\n‸"),
        ("- a\n\n  mo‸re", .quote, "- a\n\n  more\n\n  > ‸"),
        ("- a\n\n  ```\n  co‸de\n  ```", .divider, "- a\n\n  ```\n  code\n  ```\n\n  ---\n  ‸"),
        ("- a\n\n  > q\n\n  mo‸re", .divider, "- a\n\n  > q\n\n  more\n\n  ---\n  ‸"),
        ("- a\n\n  > q‸uoted", .divider, "- a\n\n  > quoted\n  >\n  > ---\n  > ‸"),
        ("- [ ] ‸", .divider, "- [ ] \n\n  ---\n  ‸"),
        ("- [ ] ta‸sk", .divider, "- [ ] task\n\n  ---\n  ‸"),
        ("- > q‸uote", .divider, "- > quote\n  >\n  > ---\n  > ‸"),
        ("1.  Step\n\n    mo‸re", .divider, "1.  Step\n\n    more\n\n    ---\n    ‸")
    ])
    func insertsBlocksAndLinks(marked: String, command: InsertCommand, expected: String) {
        #expect(Self.run(marked, Self.insert(command)) == expected)
    }

    @Test
    func insertsRefuseInCodeAndQuotedTasks() {
        #expect(Self.run("```\nco‸de", Self.insert(.divider)) == nil)
        #expect(Self.run("> quo‸te", Self.insert(.taskList)) == nil)
        #expect(Self.run("- [ ] ‸", Self.insert(.taskList)) == nil)
        #expect(Self.run("⟨one\ntwo⟩", Self.insert(.link)) == nil)
        #expect(Self.run("Hello\r⟨\n⟩World", Self.insert(.link)) == nil)
    }

    /// Each block source mode inserts reads back as the kind the rendered view's insert makes.
    @Test(arguments: [InsertCommand.divider, .codeBlock, .table, .taskList, .quote])
    func insertedBlocksReadAsTheRenderedInsert(command: InsertCommand) throws {
        let source = try #require(Self.run("Text‸", Self.insert(command)))
        let (text, _) = Self.unmarked(source)
        var rendered = MarkdownParser.parse(SourceBuffer("Text"))
        rendered.insert(command, at: 0)
        let written = MarkdownParser.parse(SourceBuffer(text))
        // The empty paragraph the rendered view keeps after a divider writes nothing.
        #expect(written.leaves.map(\.kind.signature) == (0..<rendered.unwrittenStart).map { rendered.leaves[$0].kind.signature })
    }

    @Test
    func frontMatterGetsALineToTypeOn() {
        #expect(Self.run("Bo‸dy", Self.insert(.frontMatter)) == "---\n‸\n---\n\nBody")
        #expect(Self.run("---\ntitle: x\n---\nBo‸dy", Self.insert(.frontMatter)) == "---\ntitle: x\n‸\n---\nBody")
        #expect(Self.run("---\n\nBo‸dy", Self.insert(.frontMatter)) == "---\n‸\n---\n\n---\n\nBody", "Opens with a divider")
        // Asked again before a field is typed.
        #expect(Self.run("---\n‸\n---\n\nBody", Self.insert(.frontMatter)) == "---\n‸\n---\n\nBody")
        #expect(Self.run("---\n‸\n---\n\nBody", Self.insert(.tags)) == "---\ntags: [‸]\n---\n\nBody")
        #expect(Self.run("---\r\n ‸\r\n---\r\nBody", Self.insert(.tags)) == "---\r\ntags: [‸]\r\n---\r\nBody")
    }

    @Test(arguments: [
        ("Bo‸dy", "---\ntags: [‸]\n---\n\nBody"),
        ("---\ntags: [a]\n---\nBo‸dy", "---\ntags: [a, ‸]\n---\nBody"),
        ("---\ntags:\n  - a\n---\nBo‸dy", "---\ntags:\n  - a\n  - ‸\n---\nBody"),
        ("---\r\ntitle: x\r\n---\r\nBo‸dy", "---\r\ntitle: x\r\ntags: [‸]\r\n---\r\nBody")
    ])
    func tagsGoThroughTheHeadersWriter(marked: String, expected: String) {
        #expect(Self.run(marked, Self.insert(.tags)) == expected)
    }

    @Test
    func tagsMatchTheHeadersEdit() throws {
        var document = MarkdownParser.parse(SourceBuffer("---\ntags: [a]\n---\nBody\n"))
        document.editFrontMatter(.addTag("b"))
        let source = try #require(Self.run("---\ntags: [a]\n---\nBo‸dy\n", Self.insert(.tags)))
        #expect(source.replacingOccurrences(of: "‸", with: "b") == String(utf8: MarkdownSerializer.serialize(document).bytes))
    }

    @Test
    func footnotesNumberAfterTheFilesNotes() {
        let text = "One[^1] two[^7]\n\n[^1]: a\n> [^7]: b\n    [^9]: code\n\n```\n[^12]: fenced\n```\n" as NSString
        let label = SourceCommands.footnoteLabel(in: text, states: Self.states(of: text))
        #expect(label == "8")
        #expect(MarkdownParser.parse(SourceBuffer(text as String)).newFootnote(forMarkerIn: 0).label == label)
        #expect(SourceCommands.footnoteLabel(in: "No notes" as NSString, states: Self.states(of: "No notes")) == "1")
    }

    @Test(arguments: [
        ("A ‸note", "A [^2]note\n\n[^2]: ‸"),
        ("A ‸note\n", "A [^2]note\n\n[^2]: ‸"),
        ("Last‸", "Last[^2]\n\n[^2]: ‸"),
        ("⟨Sentence.\n⟩Next", "Sentence.[^2]\nNext\n\n[^2]: ‸"),
        ("Hello\n‸", "Hello\n[^2]\n\n[^2]: ‸"),
        ("Hello\n\n‸", "Hello\n\n[^2]\n\n[^2]: ‸"),
        ("Hello\n‸\n", "Hello\n[^2]\n\n[^2]: ‸")
    ])
    func footnoteAddsAMarkerAndItsNote(marked: String, expected: String) {
        let command: Command = { SourceCommands.footnote(label: "2", in: $0, selection: $1, states: $2) }
        #expect(Self.run(marked, command) == expected)
    }

    @Test
    func footnoteMarkersStayOutOfCode() {
        let command: Command = { SourceCommands.footnote(label: "1", in: $0, selection: $1, states: $2) }
        #expect(Self.run("a `co‸de` b", command) == nil)
        #expect(!Self.can("a `co‸de` b", { SourceCommands.canInsert(.footnote, in: $0, selection: $1, states: $2) }))
    }

    @Test
    func imagesGoInAsParagraphs() {
        let command: Command = { SourceCommands.images(["![a](a.png)", "![b](b.png)"], in: $0, selection: $1, states: $2) }
        #expect(Self.run("‸", command) == "![a](a.png)\n\n![b](b.png)‸")
        #expect(Self.run("> ‸", command) == "> ![a](a.png)\n>\n> ![b](b.png)‸")
        #expect(Self.run("⟨- item\n⟩Next", command) == "- ![a](a.png)\n\n  ![b](b.png)‸\nNext")
        #expect(Self.run("⟨one\ntwo⟩", command) == "![a](a.png)\n\n![b](b.png)‸")
        #expect(Self.run("⟨one\ntwo\n⟩three", command) == "![a](a.png)\n\n![b](b.png)‸\nthree")
        #expect(Self.run("⟨- a\n- b⟩", command) == "- ![a](a.png)\n\n  ![b](b.png)‸")
        #expect(Self.run("Roses,\\‸\nViolets", command) == "Roses,![a](a.png)\n\n![b](b.png)‸\\\nViolets")
        #expect(Self.run("| x | y |\n| - | - |\n| a ‸| b |", command) == "| x | y |\n| - | - |\n| a ![a](a.png) ![b](b.png)‸| b |")
        #expect(Self.run("Intro ⟨text\n\n| x |\n| - |\n| a |⟩\n\nAfter", command) == "Intro ![a](a.png)\n\n![b](b.png)‸\n\nAfter")
        #expect(Self.run("⟨| x |\n| - |\n| a |⟩", command) == "![a](a.png)\n\n![b](b.png)‸")
        #expect(Self.run("|⟨x|\n|-|\n|a⟩|", command) == "![a](a.png)\n\n![b](b.png)‸")
        #expect(Self.run("| x |\n| - |\n| a |⟨\n\nAfter⟩", command) == nil)
        #expect(Self.run("| x |\n| - |\n⟨| a |\n\nAfter⟩", command) == nil)
        #expect(Self.run("| ⟨x |\n| - |\n| a⟩ |", command) == "![a](a.png)\n\n![b](b.png)‸")
        #expect(Self.run("Intro\n\n⟨| x |\n| - |\n| a |\n\n⟩After", command) == "Intro\n\n![a](a.png)\n\n![b](b.png)‸\n\nAfter")
        #expect(Self.run("Intro\n⟨\none⟩", command) == "Intro\n\n![a](a.png)\n\n![b](b.png)‸")
        #expect(Self.run("Intro\n‸\nAfter", command) == "Intro\n\n![a](a.png)\n\n![b](b.png)‸\n\nAfter")
        #expect(Self.run("Intro\n\n⟨\n\n⟩After", command) == "Intro\n\n![a](a.png)\n\n![b](b.png)‸\n\nAfter")
        #expect(Self.run("> Intro\n> ‸", command) == "> Intro\n>\n> ![a](a.png)\n>\n> ![b](b.png)‸")
        let can = { (marked: String) in Self.can(marked) { SourceCommands.canInsert(.image, in: $0, selection: $1, states: $2) } }
        #expect(!can("| x |\n| - |\n⟨| a |\n\nAfter⟩"))
        #expect(can("| ⟨x |\n| - |\n| a⟩ |"))
    }

    @Test(arguments: [
        ("- ‸\n  - child", "- <img src=\"s.png\" alt=\"Sketch\" width=\"320\"\n  height=\"120\">‸\n  - child"),
        ("⟨one⟩\ntwo", "<img src=\"s.png\" alt=\"Sketch\" width=\"320\"\nheight=\"120\">‸\ntwo"),
        ("Intro\n\n‸", "Intro\n\n<img src=\"s.png\" alt=\"Sketch\" width=\"320\" height=\"120\">‸"),
        ("Intro ‸", "Intro <img src=\"s.png\" alt=\"Sketch\" width=\"320\" height=\"120\">‸"),
        ("⟨one⟩  \ntwo", "<img src=\"s.png\" alt=\"Sketch\" width=\"320\"\nheight=\"120\">‸  \ntwo"),
        ("# ‸\ntwo", "# <img src=\"s.png\" alt=\"Sketch\" width=\"320\" height=\"120\">‸\ntwo"),
        ("- a\n- ‸", "- a\n- <img src=\"s.png\" alt=\"Sketch\" width=\"320\" height=\"120\">‸")
    ])
    func aSizedImageNeverTakesInTheRestOfItsBlock(marked: String, inserted: String) {
        let tag = "<img src=\"s.png\" alt=\"Sketch\" width=\"320\" height=\"120\">"
        let result = Self.run(marked) { SourceCommands.images([tag], in: $0, selection: $1, states: $2) }
        #expect(result == inserted)
        let document = MarkdownParser.parse(SourceBuffer(Self.unmarked(inserted).0))
        for index in document.leaves.indices where document.leaves[index].kind == .htmlBlock {
            #expect(document.content(at: index) == .text("<img src=\"s.png\" alt=\"Sketch\" width=\"320\" height=\"120\">"))
        }
    }

    /// An image asked for on a line that a reload took out, or wrote a block over.
    @Test(arguments: [
        ("Intro\n\n‸\n\n---\n", "Intro\n\n---\n", "Intro\n\n![a](a.png)‸\n\n---\n"),
        ("Intro\n\n‸\n\n# Next\n", "Intro\n\n# Next\n", "Intro\n\n![a](a.png)‸\n\n# Next\n"),
        ("Intro\n\ngone‸\n\n```\ncode\n```\n", "Intro\n\n```\ncode\n```\n", "Intro\n\n![a](a.png)‸\n\n```\ncode\n```\n"),
        ("Intro\r\n\r\n‸\r\n\r\n---\r\n", "Intro\r\n\r\n---\r\n", "Intro\r\n\r\n![a](a.png)‸\r\n\r\n---\r\n"),
        ("Intro\n\n‸\n\nAfter\n", "Intro\n\n```\ncode\n```\n\nAfter\n", "Intro\n\n```\ncode\n```\n\n![a](a.png)‸\n\nAfter\n"),
        ("Intro\n\n‸\n\nAfter\n", "Intro\n\n| x |\n| - |\n\nAfter\n", "Intro\n\n| x |\n| - |\n\n![a](a.png)‸\n\nAfter\n")
    ])
    func anImageGoesInWhereALineGoneWas(marked: String, reloaded: String, inserted: String) {
        let (text, selection) = Self.unmarked(marked)
        let carried = CarriedRange.carry(selection, fromFile: text, to: reloaded)
        let result = Self.run(Self.withMarks(reloaded, selection: carried.location..<NSMaxRange(carried))) {
            SourceCommands.images(["![a](a.png)"], in: $0, selection: $1, states: $2)
        }
        #expect(result == inserted)
    }

    @Test
    func aSketchGoesInNoTableCell() {
        let can = { (marked: String) in Self.can(marked) { SourceCommands.canInsert(.sketch, in: $0, selection: $1, states: $2) } }
        #expect(!can("| x |\n| - |\n| a‸ |"))
        #expect(can("| not a table ‸|"))
        #expect(can("Intro ‸"))
    }

    @Test(arguments: [
        ("a\nb‸\nc", false, "b‸\na\nc"),
        ("a\nb‸\nc", true, "a\nc\nb‸"),
        ("a‸\nb", true, "b\na‸"),
        ("a\nb‸", false, "b‸\na"),
        ("a\r\n⟨b\r\nc⟩\r\nd", false, "⟨b\r\nc⟩\r\na\r\nd"),
        ("a‸", true, nil),
        ("‸a\nb", false, nil),
        ("---\nt: x\n---\na‸", false, nil),
        ("- a\n  1. x\n  2. y‸", false, "- a\n  1. y‸\n  2. x"),
        ("- a\n  1. x‸\n  2. y", true, "- a\n  1. y\n  2. x‸"),
        ("⟨1. a\n2. b⟩\n3. c", true, "1. c\n⟨2. a\n3. b⟩"),
        ("1. a\n⟨2. b\n3. c⟩", false, "⟨1. b\n2. c⟩\n3. a"),
        ("1. x\n2. ⟨y\n   - c⟩", false, "1. ⟨y\n   - c⟩\n2. x"),
        ("9. a\n10. b‸", false, "9. b‸\n10. a"),
        ("⟨9. a\n   - c⟩\n10. b", true, "10. b\n⟨9. a\n   - c⟩"),
        ("- a\n  1. x\n  2. y‸\n- b", true, "- a\n  1. x\n- b\n  1. y‸"),
        ("- a\n  1. x\n- b\n  1. y‸\n  2. z", false, "- a\n  1. x\n  1. y‸\n- b\n  1. z"),
        ("- a\n  1. x\n- b\n  ⟨1. y\n  2. z⟩\n  3. w", false, "- a\n  1. x\n  ⟨1. y\n  2. z⟩\n- b\n  1. w"),
        ("1. a\n   1. x\n   2. y‸\n2. b", true, "1. a\n   1. x\n2. b\n   1. y‸"),
        ("- a\n- b\n  1. y‸\n  b text\n  2. z", false, "- a\n  1. y‸\n- b\n  b text\n  1. z"),
        ("- a\n- b\n  1. y‸\n\n  2. z", false, "- a\n  1. y‸\n- b\n\n  1. z"),
        ("- b\n  1. y‸\n\nPara\n  2. z", false, "  1. y‸\n- b\n\nPara\n  2. z"),
        ("- a\n- b\n  1. y‸\n\n  Note.\n\n  2. z", false, "- a\n  1. y‸\n- b\n\n  Note.\n\n  2. z"),
        ("- a\n- b\n  1. y‸\n\n     y more\n  2. z", false, "- a\n  1. y‸\n- b\n\n     y more\n  1. z"),
        ("- a\n- b\n  1. y‸\n     - d\n  2. z", false, "- a\n  1. y‸\n- b\n     - d\n  1. z"),
        ("- a\n- b\n  1. y‸\n     > q\n  2. z", false, "- a\n  1. y‸\n- b\n     > q\n  1. z"),
        ("> - a\n>   1. x\n>   2. y\n> - b‸", false, "> - a\n>   1. x\n> - b‸\n>   1. y"),
        ("- a‸\r\n  1. x\r\n  10. y", true, "  1. x\r\n- a‸\r\n  1. y"),
        ("- a\n  1. x\n  2. y\n- b‸", false, "- a\n  1. x\n- b‸\n  1. y"),
        ("- a‸\n  1. x\n  2. y", true, "  1. x\n- a‸\n  1. y"),
        ("2. a‸\n   1. x\n      more\n   2. y\n3. c", true, "   1. x\n2. a‸\n      more\n   1. y\n3. c"),
        ("1. a\n   1. x\n   2. y\n⟨2. b\n   1. p⟩", false, "1. a\n   1. x\n⟨2. b\n   1. p⟩\n   2. y"),
        ("1. a\n   1. x\n   2. y\n⟨- b\n  1. p⟩", false, "1. a\n   1. x\n⟨- b\n  1. p⟩\n   2. y"),
        ("9. a\n   1. x\n   2. y\n10. b‸", false, "9. a\n   1. x\n10. b‸\n   2. y"),
        ("> 1. a\n> 2. b‸", false, "> 1. b‸\n> 2. a"),
        ("1. a\n⟨2. b\n\nPara⟩", false, "⟨2. b\n\nPara⟩\n1. a"),
        ("1) a\n2. b‸", false, "2. b‸\n1) a"),
        ("1. x\n   1. c\n2. y‸", false, "1. x\n2. y‸\n   1. c")
    ])
    func movesLines(marked: String, down: Bool, expected: String?) {
        #expect(Self.run(marked, Self.move(down: down)) == expected)
    }
}

extension LeafKind {
    /// The kind without its identities, to compare two parses.
    fileprivate var signature: String {
        switch self {
        case .tableRow(let row):
            "tableRow(\(row.role))"
        case .code:
            "code"
        default:
            "\(self)"
        }
    }
}
