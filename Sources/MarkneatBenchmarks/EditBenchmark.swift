import AppKit
@_spi(Benchmarks) import MarkneatEditor
import MarkneatKit

/// Edits and commands whose cost grows with a block or the whole document, each on a document generated for it, in the
/// rendered view off screen: Return among typing (no save between) in the middle of a 40,000-item numbered list and of
/// an outline of 40,000 items under one bullet, typing in the middle of a paragraph just under the size that shows as segments, ⌘A
/// then Paragraph, Bold, or Copy over the rich fixture, Replace All over 100,000 matches, saving each list after its
/// keystrokes and a paragraph of 2,000 styled spans after one, a key typed after the numbered list's save, which
/// renumbered every item after the Returns, Code Block on a long hard-broken paragraph, and Paragraph on a long code
/// block whose lines read as styled Markdown, then saving it; a block dragged by its handle: a table of 20,000 rows,
/// a paragraph over it, and an item holding 40,000 items; and saving the rich fixture opening on a `---` divider after
/// one edit; typing in a link definition's label and in its destination above 100,000 paragraphs holding brackets, and
/// Replace All over 2,000 link definitions' destinations; and a letter typed into the empty paragraph Return twice leaves
/// mid-way through a 40,000-item numbered list and a bulleted one, and Backspace, by turns; and typing in the widest cell
/// of a table's column near its top, and pasting thousands of paragraphs into a table's cell.
@MainActor
enum EditBenchmark {
    static let scenarioNames = [
        "numberedList", "outline", "longParagraph", "selectAllParagraph", "selectAllBold", "selectAllCopy", "replaceAll",
        "styledSpans", "dragBlock", "codeBlockStyle", "paragraphStyle", "dividerSave", "definitionLabel", "definitionDestination",
        "definitionsReplaceAll", "numberedListCut", "bulletListCut", "tableWidestCell", "pasteIntoCell"
    ]

    /// How many items each list has, and the size of the paragraph typed in: just under
    /// `BlockRenderer.paragraphSegmentThreshold` (256 KiB), past which it would show as segments of plain text.
    static let listItems = 40_000
    /// How many rows the dragged table has.
    static let tableRows = 20_000
    static let paragraphBytes = 250_000
    /// How many lines the paragraph Code Block makes code has: few enough that it stays under `paragraphBytes`.
    static let hardBrokenLineCount = 6_000
    /// How many lines the code block Paragraph makes a paragraph has, each read as six spans: raw HTML, code, emphasis,
    /// two links, and a break.
    static let codeLineCount = 3_000
    /// How many paragraphs are pasted into a table's cell.
    static let pastedParagraphs = 4_000
    /// How many paragraphs follow the link definition typed in, each with brackets naming no definition: some 10 MB.
    static let bracketedParagraphs = 100_000
    /// How many link definitions Replace All rewrites, each with a paragraph naming it.
    static let replacedDefinitions = 2_000

    struct Report: Codable {
        /// The size of the rich fixture the ⌘A commands run over, which their target scales with.
        var megabytes: Int
        var fileMegabytes: Double?
        /// A keystroke a frame, each committed to the model, laid out, and drawn (`ScrollBenchmark.frame`).
        var scenarios: [ScenarioReport] = []
        /// ⌘A before each command over a whole document (the slowest, unheld to a target), then each command over the rich
        /// fixture, through drawing.
        var selectAllMilliseconds: Double?
        var selectAllParagraphMilliseconds: Double?
        var selectAllBoldMilliseconds: Double?
        var selectAllCopyMilliseconds: Double?
        /// Replace All: finding the matches, as the find bar searches the text block by block, then replacing them; its
        /// target holds both, as AppKit finds them on the main actor before handing them over.
        var replaceAllMatches: Int?
        var replaceAllFindMilliseconds: Double?
        var replaceAllMilliseconds: Double?
        /// Writing the document out, re-checking what's written as a save does (`ScrollBenchmark.serializeTime`): each
        /// list after its keystrokes, and the paragraph of styled spans after one typed character.
        var numberedListSaveMilliseconds: Double?
        var outlineSaveMilliseconds: Double?
        var styledSpansSaveMilliseconds: Double?
        /// Code Block on a paragraph of `hardBrokenLineCount` hard-broken lines, one word bold, and Paragraph on a code block of
        /// `codeLineCount` lines of code that read as Markdown with styles and links, each through drawing; then writing
        /// the paragraph out.
        var codeBlockStyleMilliseconds: Double?
        var paragraphStyleMilliseconds: Double?
        var paragraphStyleSaveMilliseconds: Double?
        /// Writing the rich fixture out after one typed character, opened on a `---` divider with text under it, which a
        /// `---` or `...` line anywhere below would make front matter (`MarkdownSerializer`).
        var dividerSaveMilliseconds: Double?
        /// ⌘V of `pastedParagraphs` paragraphs into a cell of a row deep in a table, each a line of the cell, through
        /// drawing.
        var pasteIntoCellMilliseconds: Double?
        /// Replace All over `replacedDefinitions` link definitions' destinations, through drawing.
        var definitionsReplaceAllMilliseconds: Double?
        var artifacts = ArtifactCounts()
        var conditions: RunConditions
        var gates: [GateResult] = []
    }

    /// Every scenario in order, or only the one named, over a rich fixture of `megabytes` MB for the ⌘A commands.
    static func run(megabytes: Int, only name: String?) -> Report {
        let conditions = RunConditions.now()
        var report = Report(megabytes: megabytes, conditions: conditions)
        // Made once, for the first ⌘A command: each parses it into a view of its own.
        var rich: String?
        for scenario in scenarioNames where name == nil || name == scenario {
            // A pool each, as the app gets one per event: what a scenario lets go of (its window, and the document
            // view in it) would otherwise pile up until the run ends, and later scenarios would run beside it.
            autoreleasepool {
                run(scenario, megabytes: megabytes, rich: &rich, into: &report)
            }
        }
        report.conditions = conditions.merged(with: .now())
        report.gates = Gates.edit(report)
        return report
    }

    /// Scenario `scenario`, its results put in the report; `rich` is the rich fixture of `megabytes` MB once made.
    private static func run(_ scenario: String, megabytes: Int, rich: inout String?, into report: inout Report) {
        switch scenario {
        case "numberedList":
            let shown = keystrokes(scenario, in: numberedList(), at: (listItems / 2, .max), keys: listKeys, typingAfterSave: true, into: &report)
            report.numberedListSaveMilliseconds = Percentiles.round(ScrollBenchmark.serializeTime(shown))
        case "outline":
            let shown = keystrokes(scenario, in: outline(), at: (listItems / 2, .max), keys: listKeys, into: &report)
            report.outlineSaveMilliseconds = Percentiles.round(ScrollBenchmark.serializeTime(shown))
        case "longParagraph":
            typeInLongParagraph(into: &report)
        case "replaceAll":
            replaceAll(into: &report)
        case "dragBlock":
            dragBlock(into: &report)
        case "codeBlockStyle":
            let lines = MarkdownParser.parse(SourceBuffer(hardBrokenLines()))
            report.codeBlockStyleMilliseconds = selectAll(scenario, in: lines, into: &report) { list in
                list.pressBlockStyle(.codeBlock)
            }
        case "paragraphStyle":
            var shown: MarkdownDocument?
            report.paragraphStyleMilliseconds = selectAll(scenario, in: MarkdownParser.parse(SourceBuffer(codeLines())), into: &report) { list in
                list.pressBlockStyle(.paragraph)
                shown = list.shownDocument
            }
            report.paragraphStyleSaveMilliseconds = shown.map { Percentiles.round(ScrollBenchmark.serializeTime($0)) }
        case "styledSpans":
            report.styledSpansSaveMilliseconds = Percentiles.round(
                ScrollBenchmark.serializeAfterEdit(MarkdownParser.parse(SourceBuffer(styledSpans())))
            )
        case "definitionLabel", "definitionDestination", "definitionsReplaceAll":
            definitions(scenario, into: &report)
        case "tableWidestCell", "pasteIntoCell":
            table(scenario, into: &report)
        case "numberedListCut", "bulletListCut":
            listCut(scenario, in: scenario == "numberedListCut" ? numberedList() : bulletList(), into: &report)
        default:
            let markdown = rich ?? Fixtures.rich(megabytes: megabytes)
            rich = markdown
            report.fileMegabytes = Percentiles.round(Double(markdown.utf8.count) / 1_000_000)
            command(scenario, over: markdown, into: &report)
        }
    }

    /// The rich fixture's `markdown` opening on a `---` divider and a line of text instead of its front matter, its own
    /// dividers written `***`, so that none closes front matter.
    private static func dividerFirst(_ markdown: String) -> MarkdownDocument {
        guard let body = markdown.range(of: "\n---\n\n").map({ markdown[$0.upperBound...] }) else {
            fatalError("The rich fixture opens on no front matter")
        }
        let document = MarkdownParser.parse(SourceBuffer("---\nIntro.\n\n" + body.replacingOccurrences(of: "\n---\n", with: "\n***\n")))
        guard document.leaves.first?.kind == .thematicBreak else {
            fatalError("The fixture doesn't open on a divider")
        }
        return document
    }

    /// The ⌘A command `name` over the rich fixture's `markdown`, or its save opened on a divider (`dividerSave`), its time
    /// put in the report. Copy's has a link definition at its end, as many documents do, which has a copy look for the
    /// labels its links name.
    private static func command(_ name: String, over markdown: String, into report: inout Report) {
        switch name {
        case "dividerSave":
            report.dividerSaveMilliseconds = Percentiles.round(ScrollBenchmark.serializeAfterEdit(dividerFirst(markdown)))
        case "selectAllParagraph":
            report.selectAllParagraphMilliseconds = selectAll(name, in: MarkdownParser.parse(SourceBuffer(markdown)), into: &report) { list in
                list.pressBlockStyle(.paragraph)
            }
        case "selectAllBold":
            report.selectAllBoldMilliseconds = selectAll(name, in: MarkdownParser.parse(SourceBuffer(markdown)), into: &report) { list in
                list.pressFormat(.bold)
            }
        default:
            let defined = MarkdownParser.parse(SourceBuffer(markdown + "[garden]: https://example.com/garden\n"))
            report.selectAllCopyMilliseconds = copyAll(defined, into: &report)
        }
    }

    /// Letters, a space after each five, in the middle of a paragraph just under the size that shows as segments.
    private static func typeInLongParagraph(into report: inout Report) {
        let paragraph = longParagraph()
        let keys = (0..<60).map { $0 % 6 == 5 ? " " : String(Fixtures.words[$0 % Fixtures.words.count].prefix(1)) }
        _ = keystrokes("longParagraph", in: paragraph, at: (0, paragraph.utf16.count / 2), keys: keys, into: &report)
    }

    /// Two letters then Return, over and over, at the end of a list's item: each Return makes an item that the next
    /// letters go into, so none ends the list.
    private static let listKeys = (0..<60).map { $0 % 3 == 2 ? "\n" : $0 % 3 == 0 ? "x" : "y" }

    /// Shows `markdown`, puts the caret `place.offset` into its leaf (at most its end), and presses `keys` there, a frame
    /// each ("\n" is Return), returning the document they made. With `typingAfterSave`, then saves it as autosave does
    /// and types a key, a scenario of its own (`<name>AfterSave`, which `--scenario <name>` runs too): the view goes on
    /// from the document the save wrote, as a session's does.
    static func keystrokes(
        _ name: String,
        in markdown: String,
        at place: (leaf: Int, offset: Int),
        keys: [String],
        typingAfterSave: Bool = false,
        into report: inout Report
    ) -> MarkdownDocument {
        let benchmark = ScrollBenchmark(recorder: nil)
        let shownBefore = MarkdownParser.parse(SourceBuffer(markdown))
        _ = benchmark.load(shownBefore)
        let controller = EditorController()
        benchmark.list.beginEditing(with: controller)
        guard benchmark.list.placeCaret(inLeaf: place.leaf, offset: place.offset) else {
            fatalError("\(name): no block took the caret")
        }
        let scenario = benchmark.scenario(name) {
            // The caret's screen drawn before the first key, which would otherwise draw it: its layout checked like any
            // frame's, its time not counted.
            benchmark.frame(.jumped) {}
            benchmark.startTiming()
            for key in keys {
                benchmark.frame(.edited) {
                    if key == "\n" {
                        benchmark.list.pressReturn()
                    } else {
                        benchmark.list.typeAtCaret(key)
                    }
                }
            }
        }
        report.scenarios.append(scenario)
        report.artifacts += scenario.artifacts
        // Every key landed, a letter or a block's break each: a key the view with the keyboard didn't take would time
        // nothing.
        let returns = keys.filter { $0 == "\n" }.count
        guard let shown = benchmark.list.shownDocument, shown.leaves.count == shownBefore.leaves.count + returns,
              DocumentText(shown).length == DocumentText(shownBefore).length + keys.count else {
            fatalError("\(name): not every key landed")
        }
        if typingAfterSave {
            var session = MarkdownSerializer.serialize(shown).document
            controller.commit = { change, _ in
                change(&session)
                return session
            }
            let afterSave = benchmark.scenario(name + "AfterSave") {
                benchmark.startTiming()
                benchmark.frame(.edited) {
                    benchmark.list.typeAtCaret("z")
                }
            }
            guard DocumentText(session).length == DocumentText(shown).length + 1 else {
                fatalError("\(name)AfterSave: the key didn't land")
            }
            report.scenarios.append(afterSave)
            report.artifacts += afterSave.artifacts
        }
        withExtendedLifetime(controller) {
            benchmark.window.close()
        }
        return shown
    }

    /// Shows `document`, presses ⌘A, then `command` (each a frame), and returns the command's time; ⌘A's goes in the
    /// report.
    private static func selectAll(
        _ name: String,
        in document: MarkdownDocument,
        into report: inout Report,
        _ command: (BlockListView) -> Void
    ) -> Double {
        let benchmark = ScrollBenchmark(recorder: nil)
        _ = benchmark.load(document)
        let controller = EditorController()
        benchmark.list.beginEditing(with: controller)
        guard benchmark.list.placeCaretInVisibleParagraph() else {
            fatalError("\(name): no block took the caret")
        }
        let selected = benchmark.scenario("selectAll") {
            benchmark.frame(.edited) {
                benchmark.list.pressSelectAll()
            }
        }
        let commanded = benchmark.scenario(name) {
            benchmark.frame(.edited) {
                command(benchmark.list)
            }
        }
        report.selectAllMilliseconds = max(report.selectAllMilliseconds ?? 0, selected.frameMilliseconds.max)
        report.artifacts += selected.artifacts + commanded.artifacts
        // A command that did nothing would pass for a fast one.
        guard benchmark.list.shownDocument?.leaves.isIdentical(to: document.leaves) == false || name == "selectAllCopy" else {
            fatalError("\(name): the command changed nothing")
        }
        withExtendedLifetime(controller) {
            benchmark.window.close()
        }
        return commanded.frameMilliseconds.max
    }

    /// ⌘A ⌘C onto a pasteboard of the benchmark's own, never the system's.
    private static func copyAll(_ document: MarkdownDocument, into report: inout Report) -> Double {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.afollestad.markneat.benchmark.\(UUID().uuidString)"))
        defer {
            pasteboard.releaseGlobally()
        }
        let time = selectAll("selectAllCopy", in: document, into: &report) { list in
            list.pressCopy(onto: pasteboard)
        }
        guard (pasteboard.string(forType: .string)?.utf8.count ?? 0) > document.leaves.count else {
            fatalError("selectAllCopy: nothing was copied")
        }
        return time
    }

    /// Replace All over 100,000 matches: four in each of 25,000 paragraphs, with a heading between each two, so each
    /// paragraph is a run of neighboring blocks of its own.
    private static func replaceAll(into report: inout Report) {
        var markdown = ""
        for number in 0..<25_000 {
            markdown += "Paragraph \(number) has a needle, then a needle, a third needle, and a last needle.\n\n## Heading \(number)\n\n"
        }
        let benchmark = ScrollBenchmark(recorder: nil)
        _ = benchmark.load(MarkdownParser.parse(SourceBuffer(markdown)))
        let controller = EditorController()
        benchmark.list.beginEditing(with: controller)
        let start = DispatchTime.now()
        let matches = benchmark.list.findMatches(of: "needle")
        report.replaceAllFindMilliseconds = Percentiles.round(ScrollBenchmark.milliseconds(since: start))
        let replaced = benchmark.scenario("replaceAll") {
            benchmark.frame(.edited) {
                benchmark.list.replaceAll(matches, with: "thread")
            }
        }
        guard matches.count == 100_000, benchmark.list.findMatches(of: "needle").isEmpty else {
            fatalError("replaceAll: \(matches.count) matches found, or some left")
        }
        report.replaceAllMatches = matches.count
        report.replaceAllMilliseconds = replaced.frameMilliseconds.max
        report.artifacts += replaced.artifacts
        withExtendedLifetime(controller) {
            benchmark.window.close()
        }
    }

    /// Typing in a link definition's label, each key defining another label and leaving the last one undefined, or in
    /// its destination, over paragraphs holding brackets; or Replace All over many definitions.
    private static func definitions(_ scenario: String, into report: inout Report) {
        switch scenario {
        case "definitionLabel":
            let shown = keystrokes(scenario, in: bracketedParagraphsUnderADefinition(), at: (0, 6), keys: definitionKeys, into: &report)
            // Typed into the label, each key defining another.
            guard shown.references.definition(for: "label" + definitionKeys.joined()) != nil else {
                fatalError("\(scenario): the keys didn't retype the label")
            }
        case "definitionDestination":
            _ = keystrokes(scenario, in: bracketedParagraphsUnderADefinition(), at: (0, .max), keys: definitionKeys, into: &report)
        default:
            definitionsReplaceAll(into: &report)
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

    /// A block dragged by its handle, a step of the pointer a frame, down the whole document as scrolling past the view's
    /// edge takes it: a table of `tableRows` rows taken whole (`dragTable`), a paragraph carried over it
    /// (`dragOverTable`), whose drops between rows go to the table's nearer edge, and an item holding `listItems` items
    /// between two quotes (`dragNestedItems`), where it can go only if none is a task.
    private static func dragBlock(into report: inout Report) {
        let rows = (0..<tableRows).map { "| Row \($0) | Value \($0) |" }.joined(separator: "\n")
        let table = "Above the table.\n\n| Name | Value |\n|---|---|\n" + rows + "\n\nBelow the table.\n"
        let items = (0..<listItems).map { "  - Item \($0)" }.joined(separator: "\n")
        let nested = "> Quoted above.\n\n- Outline\n" + items + "\n\n> Quoted below.\n"
        for (name, markdown, leaf) in [("dragTable", table, 1), ("dragOverTable", table, 0), ("dragNestedItems", nested, 1)] {
            let benchmark = ScrollBenchmark(recorder: nil)
            _ = benchmark.load(MarkdownParser.parse(SourceBuffer(markdown)))
            let controller = EditorController()
            benchmark.list.beginEditing(with: controller)
            let steps = 60
            var targets = 0
            let scenario = benchmark.scenario(name) {
                guard let drag = benchmark.list.pressHandle(ofLeaf: leaf) else {
                    fatalError("\(name): no block to take")
                }
                benchmark.startTiming()
                for step in 0..<steps {
                    benchmark.frame(.edited) {
                        targets += benchmark.list.dragHandle(drag, toFraction: Double(step + 1) / Double(steps + 1)) ? 1 : 0
                    }
                }
                benchmark.list.releaseHandle()
            }
            // A step with nowhere to drop would time nothing.
            guard targets == steps else {
                fatalError("\(name): \(steps - targets) steps had nowhere to drop")
            }
            report.scenarios.append(scenario)
            report.artifacts += scenario.artifacts
            withExtendedLifetime(controller) {
                benchmark.window.close()
            }
        }
    }

    static let definitionKeys = (0..<30).map { String(Fixtures.words[$0 % Fixtures.words.count].prefix(1)) }

    /// A link definition, `[label]: /url`, over `bracketedParagraphs` paragraphs whose brackets name no definition and
    /// whose words aren't the label's, though one starts as it does, so each paragraph is searched for its words.
    static func bracketedParagraphsUnderADefinition() -> String {
        "[label]: /url\n\n" + (0..<bracketedParagraphs).map { "Paragraph \($0) cites [note \($0)] and later goes on with more words.\n" }
            .joined(separator: "\n")
    }

    static func numberedList() -> String {
        (1...listItems).map { "\($0). Item \($0) of the list" }.joined(separator: "\n") + "\n"
    }

    static func outline() -> String {
        "- The one bullet\n" + (1...listItems).map { "  - Point \($0) under it" }.joined(separator: "\n") + "\n"
    }

    /// One paragraph of `paragraphBytes` bytes, styled as the rich fixture's are.
    static func longParagraph() -> String {
        var generator = SplitMix(seed: 25)
        var output = ""
        while output.utf8.count < paragraphBytes - 600 {
            output += (output.isEmpty ? "" : " ") + Fixtures.sentence(&generator, words: 40)
        }
        return output + "\n"
    }

    /// A paragraph of `hardBrokenLineCount` lines, each ending in a hard break, one word bold: plain text only, its
    /// conversion to code took a shortcut and never wrote each line as Markdown. First in the document, and short
    /// enough to show as one block, it takes the caret ⌘A starts from.
    static func hardBrokenLines() -> String {
        (0..<hardBrokenLineCount).map { $0 == 0 ? "**Bold** line \($0)\\" : "Line \($0) of the paragraph\\" }.joined(separator: "\n")
            + "\nThe end\n"
    }

    /// A paragraph, which holds the caret ⌘A starts from, then a code block of `codeLineCount` lines whose generics, code,
    /// emphasis, and links (an autolink and a bare URL) read as Markdown.
    static func codeLines() -> String {
        let lines = (0..<codeLineCount).map { "let a\($0): Array<Int> = [] // `x` *y* <https://a.example/\($0)> or https://b.example/\($0) end" }
        return "Before it.\n\n```\n" + lines.joined(separator: "\n") + "\n```\n"
    }

    /// One paragraph of 2,000 styled spans, a few words apart.
    static func styledSpans() -> String {
        let styles = ["**strong**", "*emphasis*", "`code`", "~~struck~~", "[link](https://example.com/page)"]
        return (0..<2_000).map { "words before \(styles[$0 % styles.count])" }.joined(separator: " ") + ".\n"
    }
}
