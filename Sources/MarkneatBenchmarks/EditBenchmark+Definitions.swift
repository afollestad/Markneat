import AppKit
@_spi(Benchmarks) import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit

/// Link definitions and footnotes: typing in a definition's label or destination, or in a footnote's label or what it
/// says, and Replace All over many definitions.
extension EditBenchmark {
    /// Typing in a link definition's label, each key defining another label and leaving the last one undefined, or in
    /// its destination, over footnotes in quotes and paragraphs holding brackets; or Replace All over many definitions.
    static func definitions(_ scenario: String, into report: inout Report) {
        switch scenario {
        case "definitionLabel":
            let shown = keystrokes(
                scenario, in: bracketedParagraphsUnderADefinition(), at: (0, 6), keys: retypedLetters, growth: letters.count, into: &report
            )
            // Typed into the label, each key defining another.
            guard shown.references.definition(for: "label" + letters.joined()) != nil else {
                fatalError("\(scenario): the keys didn't retype the label")
            }
        case "definitionDestination":
            _ = keystrokes(
                scenario, in: bracketedParagraphsUnderADefinition(), at: (0, .max), keys: retypedLetters, growth: letters.count, into: &report
            )
        default:
            definitionsReplaceAll(into: &report)
        }
    }

    /// Typing in a footnote's label, each key defining another label and leaving the last one undefined, above paragraphs
    /// naming other footnotes; in what the first of many footnotes in one block says, which defines no other label; or
    /// references to one of them at a paragraph's end, each `]` making its marker (`InputRules`).
    static func footnotes(_ scenario: String, into report: inout Report) {
        if scenario == "footnoteReference" {
            let reference = [" ", "[", "^", "n", "1", "]"]
            // Each reference shows as a space and its marker.
            let growth = 5 * 2
            let keys = retyping(Array(repeating: reference, count: 5).flatMap(\.self), growth: growth)
            let shown = keystrokes(scenario, in: notedParagraphs(), at: (0, .max), keys: keys, growth: growth, into: &report)
            guard shown.content(at: 0).asInline.spans.count(where: { $0.style == .footnoteReference(label: "n1") }) == 5 else {
                fatalError("\(scenario): the references typed didn't become markers")
            }
        } else if scenario == "footnoteLabel" {
            let shown = keystrokes(
                scenario, in: bracketedParagraphsUnderAFootnote(), at: (0, 7), keys: retypedLetters, growth: letters.count, edited: [1],
                into: &report
            )
            guard shown.references.definesFootnote("label" + letters.joined()) else {
                fatalError("\(scenario): the keys didn't retype the label")
            }
        } else {
            let opening = "[^n0]: Note 0 says this".count
            let shown = keystrokes(
                scenario, in: notedParagraphs(), at: (notedParagraphCount, opening), keys: retypedLetters, growth: letters.count, into: &report
            )
            guard shown.references.footnotes.count == notedParagraphCount else {
                fatalError("\(scenario): the keys changed the labels defined")
            }
        }
    }

    /// Replace All of `http:` with `https:` over `replacedDefinitions` link definitions, each named by a paragraph.
    private static func definitionsReplaceAll(into report: inout Report) {
        let definitions = (0..<replacedDefinitions).map { "[d\($0)]: http://example.com/\($0)" }
        let paragraphs = (0..<replacedDefinitions).map { "Paragraph \($0) links to [d\($0)]." }
        let benchmark = ScrollBenchmark(recorder: nil)
        _ = benchmark.load(MarkdownParser.parse(SourceBuffer((paragraphs + definitions).joined(separator: "\n\n") + "\n")))
        let controller = EditorController()
        benchmark.list.beginEditing(with: controller)
        let matches = benchmark.list.findMatches(of: "http:")
        let replaced = benchmark.scenario("definitionsReplaceAll") {
            benchmark.frame(.edited) {
                benchmark.list.replaceAll(matches, with: "https:")
            }
        }
        guard matches.count == replacedDefinitions, benchmark.list.findMatches(of: "http:").isEmpty,
              benchmark.list.shownDocument?.references.definition(for: "d0")?.destination == "https://example.com/0" else {
            fatalError("definitionsReplaceAll: \(matches.count) matches found, or some left")
        }
        report.definitionsReplaceAllMilliseconds = replaced.frameMilliseconds.max
        report.artifacts += replaced.artifacts
        withExtendedLifetime(controller) {
            benchmark.window.close()
        }
    }

    private static let letters = (0..<30).map { String(Fixtures.words[$0 % Fixtures.words.count].prefix(1)) }
    private static let retypedLetters = retyping(letters, growth: letters.count)

    /// A link definition, `[label]: /url`, over `replacedDefinitions` footnotes, a quote each, whose labels no key
    /// changes, so only each one's first line is read, and `bracketedParagraphs` paragraphs whose brackets name no
    /// definition and whose words aren't the label's, though one starts as it does, so each paragraph is searched for
    /// its words.
    private static func bracketedParagraphsUnderADefinition() -> String {
        let notes = (0..<replacedDefinitions).map { "> [^m\($0)]: Note \($0) says this.\n" }
        let paragraphs = (0..<bracketedParagraphs).map { "Paragraph \($0) cites [note \($0)] and later goes on with more words.\n" }
        return (["[label]: /url\n"] + notes + paragraphs).joined(separator: "\n")
    }

    /// A footnote, `[^label]: A note.`, then two paragraphs of 300 KB, the first edited before the run (shown whole, as
    /// an edited one is) and the second shown as segments, then `replacedDefinitions` more notes and as many link
    /// definitions, a block each: every note read again as each key changes the label, no link's definition. Over
    /// `bracketedParagraphs` paragraphs naming other notes, which a note's label leaves as they are, as it does the long
    /// ones, which name others too.
    private static func bracketedParagraphsUnderAFootnote() -> String {
        let long = (0..<9_500).map { "Long cites [^k\($0)] and goes on. " }.joined() + "\n"
        let notes = (0..<replacedDefinitions).map { "[^m\($0)]: Note \($0) says this.\n" }
        let links = (0..<replacedDefinitions).map { "[d\($0)]: /d\($0)\n" }
        let paragraphs = (0..<bracketedParagraphs).map { "Paragraph \($0) cites [^n\($0)] and later goes on with more words.\n" }
        return (["[^label]: A note.\n", long, long] + notes + links + paragraphs).joined(separator: "\n")
    }

    /// How many footnotes `notedParagraphs()` writes in one block: about as many as a block shows whole, unsegmented,
    /// which the caret is put in.
    private static let notedParagraphCount = 500

    /// `notedParagraphCount` paragraphs each naming a footnote, then the footnotes, one block whose every label each key
    /// compares, the first typed in.
    private static func notedParagraphs() -> String {
        let paragraphs = (0..<notedParagraphCount).map { "Paragraph \($0) cites a note.[^n\($0)]\n\n" }
        let notes = (0..<notedParagraphCount).map { "[^n\($0)]: Note \($0) says this.\n" }
        return (paragraphs + notes).joined()
    }
}
