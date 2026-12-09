import Foundation
import Testing

@testable import MarkneatKit

/// Source mode's Format and Insert commands (`SourceCommands`). Texts mark the selection with `⟨` and `⟩`, or a caret
/// with `‸`, before and after.
struct SourceCommandsTests {
    typealias Command = (NSString, NSRange, @escaping SourceLineStates) -> SourceEdit?

    /// `command` over `marked`, and the text after it, marked the same way; nil when it does nothing.
    static func run(_ marked: String, _ command: Command) -> String? {
        let (text, selection) = unmarked(marked)
        let string = text as NSString
        guard let edit = command(string, selection, states(of: string)) else {
            return nil
        }
        return withMarks(applying(edit, to: text), selection: edit.selection)
    }

    static func toggle(_ format: InlineFormat) -> Command {
        { SourceCommands.toggle(format, in: $0, selection: $1, states: $2) }
    }

    static func apply(_ style: BlockStyle) -> Command {
        { SourceCommands.apply(style, in: $0, selection: $1, states: $2) }
    }

    static func insert(_ command: InsertCommand) -> Command {
        { SourceCommands.insert(command, in: $0, selection: $1, states: $2) }
    }

    static func shift(outward: Bool) -> Command {
        { SourceCommands.shiftItems(outward: outward, in: $0, selection: $1, states: $2) }
    }

    static func move(down: Bool) -> Command {
        { SourceCommands.moveLines(down: down, in: $0, selection: $1, states: $2) }
    }

    /// Whether `check` says yes over `marked`.
    static func can(_ marked: String, _ check: (NSString, NSRange, @escaping SourceLineStates) -> Bool) -> Bool {
        let (text, selection) = unmarked(marked)
        let string = text as NSString
        return check(string, selection, states(of: string))
    }

    static func unmarked(_ marked: String) -> (String, NSRange) {
        var text = ""
        var start = 0
        var end = 0
        for character in marked {
            switch character {
            case "⟨":
                start = text.utf16.count
            case "⟩":
                end = text.utf16.count
            case "‸":
                start = text.utf16.count
                end = start
            default:
                text.append(character)
            }
        }
        return (text, NSRange(location: start, length: end - start))
    }

    static func withMarks(_ text: String, selection: Range<Int>) -> String {
        let units = Array(text.utf16)
        func slice(_ range: Range<Int>) -> String {
            String(utf16CodeUnits: Array(units[range]), count: range.count)
        }
        if selection.isEmpty {
            return slice(0..<selection.lowerBound) + "‸" + slice(selection.lowerBound..<units.count)
        }
        return slice(0..<selection.lowerBound) + "⟨" + slice(selection) + "⟩" + slice(selection.upperBound..<units.count)
    }

    static func applying(_ edit: SourceEdit, to text: String) -> String {
        let result = NSMutableString(string: text)
        for change in edit.changes.reversed() {
            result.replaceCharacters(in: NSRange(location: change.range.lowerBound, length: change.range.count), with: change.text)
        }
        return result as String
    }

    /// Each line's starting state, read down from the top as the highlighter reads it.
    static func states(of text: NSString) -> SourceLineStates {
        var states: [Int: MarkdownLineLexer.State] = [:]
        var state = MarkdownLineLexer.State.normal
        var location = 0
        while true {
            states[location] = state
            var end = 0
            var contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            let line = Array(text.substring(with: NSRange(location: location, length: contentsEnd - location)).utf16)
            state = MarkdownLineLexer.state(after: line, startingIn: state, isFirstLine: location == 0)
            guard end > location else {
                break
            }
            location = end
        }
        return { states[$0] ?? .normal }
    }

    // MARK: Inline formats

    @Test(arguments: [
        ("a ⟨word⟩ here", InlineFormat.bold, "a **⟨word⟩** here"),
        ("a **⟨word⟩** here", .bold, "a ⟨word⟩ here"),
        ("a ⟨**word**⟩ here", .bold, "a ⟨word⟩ here"),
        ("a __⟨word⟩__ here", .bold, "a ⟨word⟩ here"),
        ("a ⟨word⟩ here", .italic, "a *⟨word⟩* here"),
        ("a _⟨word⟩_ here", .italic, "a ⟨word⟩ here"),
        ("⟨***x***⟩", .bold, "⟨*x*⟩"),
        ("*⟨x⟩*", .bold, "***⟨x⟩***"),
        ("a ⟨word⟩ here", .strikethrough, "a ~~⟨word⟩~~ here"),
        ("a ~⟨word⟩~ here", .strikethrough, "a ⟨word⟩ here"),
        ("a ⟨word⟩ here", .underline, "a <u>⟨word⟩</u> here"),
        ("a <ins>⟨word⟩</ins> here", .underline, "a ⟨word⟩ here"),
        ("a ⟨word ⟩here", .bold, "a **⟨word** ⟩here"),
        ("**ab⟨cd⟩ef**", .bold, "**ab**⟨cd⟩**ef**"),
        ("**ab**⟨cd⟩", .bold, "**ab⟨cd⟩**"),
        ("⟨ab**cd**ef⟩", .bold, "**⟨abcdef⟩**"),
        ("# ⟨Title⟩", .italic, "# *⟨Title⟩*"),
        ("- ⟨one\n- two⟩", .bold, "- **⟨one**\n- **two⟩**"),
        ("⟨one\n\ntwo⟩", .bold, "**⟨one**\n\n**two⟩**"),
        ("| ⟨a | b⟩ |", .bold, "| **⟨a** | **b⟩** |"),
        ("⟨| a | b |⟩", .bold, "⟨| **a** | **b** |⟩"),
        ("x ⟨`code`⟩ y", .bold, "x **⟨`code`⟩** y"),
        ("x ⟨a `c` b⟩", .code, "x ⟨``a `c` b``⟩"),
        ("x `⟨co⟩de` y", .code, "x ⟨co⟩de y"),
        ("a ***⟨word⟩*** b", .italic, "a **⟨word⟩** b"),
        ("a **_⟨word⟩_** b", .bold, "a _⟨word⟩_ b"),
        ("**a *⟨b⟩* c**", .bold, "**a** *⟨b⟩* **c**"),
        ("*x **⟨y⟩***", .italic, "*x* **⟨y⟩**"),
        ("**a *x ⟨y⟩* c**", .bold, "**a *x*** *⟨y⟩* **c**"),
        ("**x *⟨a⟩ b* y**", .bold, "**x** *⟨a⟩* ***b* y**"),
        ("**a *b ⟨c* d⟩ e**", .bold, "**a *b*** *⟨c* d⟩ **e**"),
        ("if a < b then **⟨c⟩** and d > e", .bold, "if a < b then ⟨c⟩ and d > e"),
        ("a <b>⟨word⟩</b> c", .bold, "a ⟨word⟩ c"),
        ("a <em>⟨word⟩</em> c", .italic, "a ⟨word⟩ c"),
        ("<b>ab</b>⟨cd⟩", .bold, "<b>ab⟨cd⟩</b>"),
        ("see <https://x.y/*a*> ⟨b⟩", .italic, "see <https://x.y/*a*> *⟨b⟩*"),
        ("**bold ⟨text** more⟩", .italic, "**bold *⟨text*** *more⟩*"),
        ("*a ⟨b* c⟩", .bold, "*a **⟨b*** **c⟩**"),
        ("⟨some **bold⟩ text**", .strikethrough, "~~⟨some~~ **~~bold⟩~~ text**"),
        ("**bold ⟨text** more⟩", .code, "**bold ⟨`text`** `more`⟩"),
        ("**bold ⟨text**, more⟩", .italic, "**bold *⟨text***<em>, more⟩</em>"),
        ("Read *the ⟨docs*, then **run⟩ it**", .bold, "Read *the **⟨docs***<strong>, then run⟩ it</strong>"),
        ("Read *the ⟨docs* (**run⟩ it**)", .italic, "Read <em>the ⟨docs (</em>***run⟩* it**)"),
        ("⟨Roses are red,\\\n⟩Violets", .bold, "**⟨Roses are red,**\\\n⟩Violets"),
        ("⟨**Roses are red,**\\\n⟩Violets", .bold, "⟨Roses are red,\\\n⟩Violets"),
        ("Text[^1]\n\n⟨[^1]: The note.\n⟩", .italic, "Text[^1]\n\n⟨[^1]: *The note.*\n⟩"),
        ("~~a~~⟨, b⟩", .italic, "~~a~~<em>⟨, b⟩</em>"),
        ("⟨see (**bold⟩ text**)", .italic, "<em>⟨see (</em>***bold⟩* text**)")
    ])
    func formatsSelections(marked: String, format: InlineFormat, expected: String) {
        #expect(Self.run(marked, Self.toggle(format)) == expected)
    }

    @Test(arguments: [
        ("**bold ⟨text** more⟩", InlineFormat.italic),
        ("**bold ⟨text**, more⟩", .italic),
        ("*a ⟨b* c⟩", .bold),
        ("⟨some **bold⟩ text**", .strikethrough),
        ("**bold ⟨text** more⟩", .code),
        ("**a ⟨b** c **d⟩ e**", .italic),
        ("**a ⟨b**, set _id here⟩", .italic),
        ("**Note**⟨: read this⟩", .italic),
        ("⟨see (⟩**bold**", .italic)
    ])
    func formatsAcrossStylesAndBack(marked: String, format: InlineFormat) throws {
        let styled = try #require(Self.run(marked, Self.toggle(format)))
        #expect(Self.run(styled, Self.toggle(format)) == marked)
    }

    @Test(arguments: [
        ("**a**⟨, b⟩", [InlineFormat.italic, .bold, .italic], "**a**<strong>⟨, b⟩</strong>"),
        ("**bold ⟨text**, more⟩", [.strikethrough, .italic, .strikethrough], "**bold *⟨text***<em>, more⟩</em>"),
        ("⟨x⟩**b**, c", [.italic, .bold, .italic], "<strong>⟨x⟩</strong>**b**, c")
    ])
    func keepsNeighboursApartAsStylesComeOff(marked: String, formats: [InlineFormat], expected: String) {
        let result = formats.reduce(Optional(marked)) { text, format in text.flatMap { Self.run($0, Self.toggle(format)) } }
        #expect(result == expected)
    }

    @Test(arguments: [
        "⟨one\ntwo⟩", "- ⟨one\n- two⟩", "| ⟨a | b⟩ |", "⟨hello world\n⟩next"
    ])
    func formattingTwiceTakesItOffAgain(marked: String) throws {
        let bold = try #require(Self.run(marked, Self.toggle(.bold)))
        #expect(Self.run(bold, Self.toggle(.bold)) == marked)
    }

    @Test(arguments: [
        ("a ‸ b", InlineFormat.bold, "a **‸** b"),
        ("a **‸** b", .bold, "a ‸ b"),
        ("| x |\n| - |\n| c |‸", .bold, "| x |\n| - |\n| c **‸**|"),
        ("| x |\n| - |\n‸| c |", .bold, "| x |\n| - |\n|**‸** c |"),
        ("|x| is abs\\‸\nnext", .bold, "|x| is abs**‸**\\\nnext"),
        ("a *‸* b", .italic, "a ‸ b"),
        ("a **wo‸rd** b", .bold, "a wo‸rd b"),
        ("a ***wo‸rd*** b", .bold, "a *wo‸rd* b"),
        ("a ‸ b", .code, "a `‸` b"),
        ("a `‸` b", .code, "a ‸ b"),
        ("a `co‸de` b", .code, "a co‸de b"),
        ("a <u>‸</u> b", .underline, "a ‸ b"),
        ("if a < b then **c‸** -> d", .bold, "if a < b then c‸ -> d"),
        ("**‸**", .bold, "‸"),
        ("- ~~‸~~", .strikethrough, "- ‸"),
        ("**a**‸, b", .italic, "**a**<em>‸</em>, b"),
        ("**a**<em>‸</em>, b", .italic, "**a**‸, b")
    ])
    func formatsAtTheCaret(marked: String, format: InlineFormat, expected: String) {
        #expect(Self.run(marked, Self.toggle(format)) == expected)
    }

    @Test
    func emptyPairAtALineStartReadsAsABreakUntilTyped() {
        // Accepted: `****` alone is a thematic break until text goes between.
        #expect(Self.run("‸", Self.toggle(.bold)) == "**‸**")
    }

    @Test
    func emptyPairsAloneOnALineComeOffFromTheMenu() {
        #expect(Self.can("**‸**", { SourceCommands.canToggle(.bold, in: $0, selection: $1, states: $2) }))
        #expect(Self.can("- ~~‸~~", { SourceCommands.canToggle(.strikethrough, in: $0, selection: $1, states: $2) }))
        #expect(Self.run("```\na **‸** b\n```", Self.toggle(.bold)) == nil)
        #expect(Self.run("~~‸~~word", Self.toggle(.strikethrough)) == "‸word")
        #expect(Self.can("~~‸~~word", { SourceCommands.canToggle(.strikethrough, in: $0, selection: $1, states: $2) }))
    }

    @Test
    func codeAndBreaksTakeNoInlineFormats() {
        #expect(Self.run("```\n⟨code⟩\n```", Self.toggle(.bold)) == nil)
        #expect(Self.run("‸---", Self.toggle(.bold)) == nil)
        #expect(Self.run("---\n⟨title: x⟩\n---", Self.toggle(.italic)) == nil)
        #expect(!Self.can("```\nco‸de\n```", { SourceCommands.canToggle(.bold, in: $0, selection: $1, states: $2) }))
        #expect(Self.can("pro‸se", { SourceCommands.canToggle(.bold, in: $0, selection: $1, states: $2) }))
        // A triple-click takes in the line's ending.
        #expect(!Self.can("```\n⟨code\n⟩```", { SourceCommands.canToggle(.bold, in: $0, selection: $1, states: $2) }))
    }

    @Test
    func crlfLinesKeepTheirEndings() {
        #expect(Self.run("⟨one\r\ntwo⟩\r\n", Self.toggle(.bold)) == "**⟨one**\r\n**two⟩**\r\n")
    }
}
