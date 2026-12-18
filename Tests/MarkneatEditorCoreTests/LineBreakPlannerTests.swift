import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditorCore

struct LineBreakPlannerTests {
    private static let attributes: [NSAttributedString.Key: Any] = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        return [.font: NSFont.systemFont(ofSize: 15), .paragraphStyle: style]
    }()

    /// About `length` UTF-16 units of words of mixed length, ending after a space as a paragraph's segment does.
    private nonisolated static func prose(_ length: Int, seed: UInt64 = 7) -> String {
        let words = ["orchard", "between", "bridge", "lantern", "to", "across", "harbor", "the", "under", "and", "of", "a",
                     "extraordinarily", "quiet", "morning", "in", "we", "I", "letters", "slowly"]
        var state = seed
        var text = ""
        while text.utf16.count < length {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            text += words[Int((state >> 33) % UInt64(words.count))] + " "
        }
        return text
    }

    /// A layout manager laying `storage` out `width` wide, held to the text's plan where `planned`.
    private static func stack(_ storage: NSTextStorage, width: CGFloat, planned: Bool = true) -> (BlockTextLayoutManager, NSTextContainer) {
        let layoutManager = BlockTextLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        if planned {
            layoutManager.lineBreaks = LineBreakPlanner.plan(for: storage, width: width)
            layoutManager.plannedWidth = width
        }
        return (layoutManager, container)
    }

    /// Each line `layoutManager` lays out: its first character and used width.
    private static func lines(in layoutManager: BlockTextLayoutManager, _ container: NSTextContainer) -> [(start: Int, width: CGFloat)] {
        layoutManager.ensureLayout(for: container)
        var lines: [(start: Int, width: CGFloat)] = []
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, used, _, glyphs, _ in
            lines.append((layoutManager.characterIndexForGlyph(at: glyphs.location), used.width))
        }
        return lines
    }

    /// `storage` laid out `width` wide in a layout manager held to `plan`.
    private static func lines(of storage: NSTextStorage, width: CGFloat, plan: LineBreakPlan?) -> [(start: Int, width: CGFloat)] {
        let (layoutManager, container) = stack(storage, width: width, planned: false)
        defer { storage.removeLayoutManager(layoutManager) }
        layoutManager.lineBreaks = plan
        layoutManager.plannedWidth = width
        return lines(in: layoutManager, container)
    }

    @Test(arguments: [300.0, 520.0, 720.0, 1_100.0])
    func linesBreakWherePlannedAndFit(width: CGFloat) throws {
        for seed in UInt64(1)...6 {
            let text = NSAttributedString(string: Self.prose(2_048, seed: seed), attributes: Self.attributes)
            let plan = try #require(LineBreakPlanner.plan(for: text, width: width))
            let lines = Self.lines(of: NSTextStorage(attributedString: text), width: width, plan: plan)
            #expect(lines.map(\.start) == [0] + plan.breaks)
            #expect(lines.allSatisfy { $0.width <= width })
            let shortest = try #require(lines.map(\.width).min())
            #expect(shortest / width >= (width < 500 ? 0.7 : 0.8), "seed \(seed): shortest line \(shortest)")
        }
    }

    @Test
    func linesBeforeTheLastHardBreakWrapAsTheyWould() throws {
        let text = NSAttributedString(string: Self.prose(600) + "\u{2028}" + Self.prose(1_200, seed: 3), attributes: Self.attributes)
        let plan = try #require(LineBreakPlanner.plan(for: text, width: 400))
        let hardBreak = (text.string as NSString).range(of: "\u{2028}").location
        #expect(plan.balancedFrom == hardBreak + 1)
        let greedy = Self.lines(of: NSTextStorage(attributedString: text), width: 400, plan: nil).filter { $0.start <= hardBreak }
        let planned = Self.lines(of: NSTextStorage(attributedString: text), width: 400, plan: plan)
        #expect(Array(planned.prefix(greedy.count)).map(\.start) == greedy.map(\.start))
        #expect(planned.map(\.start).filter { $0 > plan.balancedFrom } == plan.breaks)
    }

    private nonisolated static let unplannable: [String] = [
        String(repeating: "漢字仮名交じり文", count: 200),
        "short " + String(repeating: "x", count: 400) + " words",
        prose(300) + "\t" + prose(300),
        String(repeating: "שלום עולם ", count: 100),
        prose(600) + "שלום " + prose(600, seed: 2),
        prose(600) + "كتاب " + prose(600, seed: 2),
        String(repeating: "这是一段关于 Swift 的中文说明，", count: 60),
        String(repeating: "ภาษาไทย เขียน ", count: 60),
        // Words TextKit would break after a slash or hyphen, at a width that leaves lines ragged held to the spaces.
        String(repeating: "see https://example.com/a/long/path/to/some-resource-name and state-of-the-art-tools ", count: 20)
    ]

    /// Long words in large text or a narrow column, among words TextKit could break after a hyphen, dash, or slash.
    @Test(arguments: [(23.0, 280.0), (17.0, 340.0), (26.0, 360.0)])
    func longWordsInLargeTextAreStillPlanned(fontSize: CGFloat, width: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize)]
        let marked = ["well-known", "and/or", "late—nobody", "2019–2021"]
        for seed in UInt64(1)...6 {
            let words = Self.prose(2_048, seed: seed).split(separator: " ")
            let text = words.enumerated().map { $0.offset % 20 == 0 ? marked[$0.offset / 20 % marked.count] : String($0.element) }
                .joined(separator: " ") + " "
            #expect(LineBreakPlanner.plan(for: NSAttributedString(string: text, attributes: attributes), width: width) != nil, "seed \(seed)")
        }
    }

    /// Korean with a jamo, as an input method shows one being composed; the rest with vowel signs drawn before their
    /// consonants, at words' starts.
    @Test(arguments: [
        "한국어 문장은 단어 사이에 띄어쓰기를 합니다. ",
        "किसी दिन लिखित किताब में कितनी बातें लिखी थीं। ",
        "কিছু দিন বেশি লেখা কিনে নিয়েছি বলে মনে হয়। ",
        "கொண்டு வேலை பேசும் கை கொடுத்து செய்தார்கள். "
    ])
    func textInScriptsSetOffBySpacesIsPlanned(sentence: String) throws {
        let text = NSAttributedString(string: String(repeating: sentence, count: 60) + "ㅎ", attributes: Self.attributes)
        for width: CGFloat in [300, 400, 520] {
            let plan = try #require(LineBreakPlanner.plan(for: text, width: width))
            #expect(Self.lines(of: NSTextStorage(attributedString: text), width: width, plan: plan).map(\.start) == [0] + plan.breaks)
        }
    }

    @Test(arguments: unplannable)
    func textThatWouldntWrapFullHeldToItsSpacesIsntPlanned(text: String) {
        #expect(LineBreakPlanner.plan(for: NSAttributedString(string: text, attributes: Self.attributes), width: 400) == nil)
    }

    /// Typing a word, or deleting `deleted` characters, `fraction` of the way through.
    @Test(arguments: [(0.15, 0), (0.5, 0), (0.85, 0), (0.95, 0), (0.99, 0), (0.97, 40), (0.5, 40), (0.62, 750)])
    func anEditEndsBalancedMovingNoLinesAboveItsLineButTheFewAbove(at fraction: Double, deleted: Int) throws {
        let width: CGFloat = 520
        let storage = NSTextStorage(string: Self.prose(2_048), attributes: Self.attributes)
        let (layoutManager, container) = Self.stack(storage, width: width)
        let before = try #require(layoutManager.lineBreaks)
        layoutManager.ensureLayout(for: container)
        let caret = Int(Double(storage.length) * fraction)
        let edit = NSRange(location: caret, length: min(deleted, storage.length - caret))
        storage.replaceCharacters(in: edit, with: deleted > 0 ? "" : "unexpectedly ")
        let after = try #require(layoutManager.lineBreaks)
        // Short of the last lines, where the lines after the edit fill out the last, none above it.
        let above = before.breaks.filter { $0 < caret }.dropLast(fraction <= 0.85 ? 0 : LineBreakPlanner.rebalancedLines)
        #expect(Array(after.breaks.prefix(above.count)) == Array(above))
        let lines = Self.lines(in: layoutManager, container)
        #expect(lines.map(\.start) == [0] + after.breaks)
        #expect(try #require(lines.last).width / width >= LineBreakPlanner.shortLine)
        // None left ragged, as TextKit would pull words up into a line a deletion shortened.
        #expect(lines.allSatisfy { $0.width / width >= LineBreakPlanner.raggedLine }, "\(lines.map { $0.width / width })")
        // Shown afresh, it lays out as it was typed.
        #expect(LineBreakPlanner.plan(for: storage, width: width) == after)
    }

    /// Lines laid out again after an edit break as a fresh layout of the edited text does, where the edit moves or ends
    /// the balanced stretch: deleting its hard break, or pasting a word too wide to plan around.
    @Test(arguments: [("\u{2028}", ""), ("\u{2028}", " "), ("", " " + String(repeating: "x", count: 120) + " ")])
    func anEditThatReplansFromEarlierLaysOutAsAFreshLayout(removed: String, inserted: String) throws {
        for width in [300.0, 340.0, 360.0, 520.0] {
            for seed in UInt64(1)...8 {
                let text = Self.prose(2_400, seed: seed) + "\u{2028}" + Self.prose(1_200, seed: seed + 100)
                let storage = NSTextStorage(string: text, attributes: Self.attributes)
                let (layoutManager, container) = Self.stack(storage, width: width)
                layoutManager.ensureLayout(for: container)
                let hardBreak = (text as NSString).range(of: "\u{2028}").location
                let edit = removed.isEmpty ? hardBreak + 200 : hardBreak
                storage.replaceCharacters(in: NSRange(location: edit, length: (removed as NSString).length), with: inserted)
                let edited = Self.lines(in: layoutManager, container).map(\.start)
                let fresh = Self.lines(of: NSTextStorage(attributedString: storage), width: width, plan: layoutManager.lineBreaks).map(\.start)
                #expect(edited == fresh, "width \(width), seed \(seed)")
            }
        }
    }

    /// No break before closing punctuation set off by a space, as French sets `!` and `:`, nor inside parentheses: TextKit
    /// never breaks there, so a plan that did would go unfollowed.
    @Test(arguments: [300.0, 520.0, 720.0])
    func linesBreakWherePlannedAroundPunctuationSetOffBySpaces(width: CGFloat) throws {
        let sentences = ["Bonjour ! Comment allez-vous ? ", "Voici la liste : pommes ; poires. ", "Un mot ( entre parenthèses ) ici. ",
                         "« Citation » dit-il. "]
        for seed in UInt64(1)...6 {
            let words = Self.prose(2_048, seed: seed).split(separator: " ")
            var text = ""
            for (index, word) in words.enumerated() {
                text += word + " " + (index % 7 == 0 ? sentences[index / 7 % sentences.count] : "")
            }
            let attributed = NSAttributedString(string: text, attributes: Self.attributes)
            let plan = try #require(LineBreakPlanner.plan(for: attributed, width: width))
            let lines = Self.lines(of: NSTextStorage(attributedString: attributed), width: width, plan: plan)
            #expect(lines.map(\.start) == [0] + plan.breaks, "seed \(seed)")
        }
    }

    /// Words a soft hyphen may split, as text pasted from the web often has, break only where planned.
    @Test(arguments: [400.0, 520.0, 720.0])
    func linesBreakWherePlannedAroundSoftHyphens(width: CGFloat) throws {
        for seed in UInt64(1)...6 {
            let words = Self.prose(2_048, seed: seed).split(separator: " ")
            let text = words.enumerated().map { $0.offset % 5 == 0 ? "extra\u{AD}ordi\u{AD}nary \($0.element)" : String($0.element) }
                .joined(separator: " ") + " "
            let attributed = NSAttributedString(string: text, attributes: Self.attributes)
            let storage = NSTextStorage(attributedString: attributed)
            let (layoutManager, container) = Self.stack(storage, width: width, planned: false)
            var block = RenderedBlock(text: attributed, appearance: .text, topPadding: 0, bottomPadding: 0, sidePadding: 0)
            (block.balancesLines, block.spacesLastLine) = (true, true)
            _ = BlockMeasurer.layOut(block, in: layoutManager, container: container, width: width, headerHeight: 0)
            let plan = try #require(layoutManager.lineBreaks)
            withExtendedLifetime(storage) {
                #expect(Self.lines(in: layoutManager, container).map(\.start) == [0] + plan.breaks, "seed \(seed)")
            }
        }
    }

    @Test
    func aLayoutManagerShownAnotherTextAfterOneItCouldntPlanPlansIt() throws {
        let storage = NSTextStorage()
        let (layoutManager, container) = Self.stack(storage, width: 400, planned: false)
        for (text, plans) in [(Self.unplannable[1], false), (Self.prose(2_048), true)] {
            let attributed = NSAttributedString(string: text, attributes: Self.attributes)
            storage.setAttributedString(attributed)
            var block = RenderedBlock(text: attributed, appearance: .text, topPadding: 0, bottomPadding: 0, sidePadding: 0)
            block.balancesLines = true
            _ = BlockMeasurer.layOut(block, in: layoutManager, container: container, width: 400, headerHeight: 0)
            #expect((layoutManager.lineBreaks != nil) == plans)
        }
    }

    @Test
    func aTextLeftToTextKitStaysSoWhileEdited() throws {
        let storage = NSTextStorage()
        let (layoutManager, container) = Self.stack(storage, width: 400, planned: false)
        let word = String(repeating: "x", count: 120) + " "
        let attributed = NSAttributedString(string: Self.prose(1_000) + word + Self.prose(1_000, seed: 2), attributes: Self.attributes)
        storage.setAttributedString(attributed)
        var block = RenderedBlock(text: attributed, appearance: .text, topPadding: 0, bottomPadding: 0, sidePadding: 0)
        block.balancesLines = true
        _ = BlockMeasurer.layOut(block, in: layoutManager, container: container, width: 400, headerHeight: 0)
        try #require(layoutManager.lineBreaks == nil)
        storage.replaceCharacters(in: (storage.string as NSString).range(of: word), with: "")
        #expect(layoutManager.lineBreaks == nil)
        let edited = NSTextStorage(attributedString: storage)
        #expect(Self.lines(in: layoutManager, container).map(\.start) == Self.lines(of: edited, width: 400, plan: nil).map(\.start))
        // Shown afresh, it lays out as it was edited.
        #expect(LineBreakPlanner.plan(for: storage, width: 400) == nil)
    }

    @Test
    func aTabTypedThenDeletedLeavesATextBalancedWhenShownAgain() throws {
        let width: CGFloat = 520
        let storage = NSTextStorage(string: Self.prose(4_096), attributes: Self.attributes)
        let (layoutManager, _) = Self.stack(storage, width: width)
        let plan = try #require(layoutManager.lineBreaks)
        storage.replaceCharacters(in: NSRange(location: storage.length / 2, length: 0), with: "\t")
        storage.replaceCharacters(in: NSRange(location: storage.length / 2, length: 1), with: "")
        #expect(layoutManager.lineBreaks == nil)
        #expect(LineBreakPlanner.plan(for: storage, width: width) == plan)
    }

    /// As undoing the later of two edits shows it.
    @Test
    func aTextEditedAgainThenShownAsItWasLaysOutAsTyped() throws {
        let width: CGFloat = 520
        let storage = NSTextStorage(string: Self.prose(4_096), attributes: Self.attributes)
        let (layoutManager, container) = Self.stack(storage, width: width)
        storage.replaceCharacters(in: NSRange(location: storage.length / 2, length: 0), with: "unexpectedly ")
        let typed = NSAttributedString(attributedString: storage)
        let plan = try #require(layoutManager.lineBreaks)
        storage.replaceCharacters(in: NSRange(location: storage.length / 10 * 9, length: 0), with: "quietly ")
        storage.setAttributedString(typed)
        var block = RenderedBlock(text: typed, appearance: .text, topPadding: 0, bottomPadding: 0, sidePadding: 0)
        block.balancesLines = true
        _ = BlockMeasurer.layOut(block, in: layoutManager, container: container, width: width, headerHeight: 0)
        #expect(layoutManager.lineBreaks == plan)
    }

    /// As measuring a huge paragraph's segments does.
    @Test
    func aTypedTextsPlanOutlastsThousandsPlannedAfterIt() throws {
        let width: CGFloat = 517
        let storage = NSTextStorage(string: Self.prose(4_096, seed: 11), attributes: Self.attributes)
        let (layoutManager, _) = Self.stack(storage, width: width)
        storage.replaceCharacters(in: NSRange(location: storage.length / 2, length: 0), with: "unexpectedly ")
        let plan = try #require(layoutManager.lineBreaks)
        for index in 0..<2_100 {
            _ = LineBreakPlanner.plan(for: NSAttributedString(string: "planned \(index) ", attributes: Self.attributes), width: width)
        }
        #expect(LineBreakPlanner.plan(for: storage, width: width) == plan)
    }

    /// Edits on a text's last few lines, at a narrow width, where too few words follow to fill them out; none leaves a
    /// line emptier than both `raggedLine` and a fresh plan's emptiest.
    @Test(arguments: [300.0, 360.0])
    func editsNearTheEndLeaveNoRaggedLine(width: CGFloat) throws {
        for seed in UInt64(1)...6 {
            for linesUp in 0..<3 {
                for edit in ["typed", "deleted", "selected"] {
                    let storage = NSTextStorage(string: Self.prose(2_048, seed: seed), attributes: Self.attributes)
                    let (layoutManager, _) = Self.stack(storage, width: width)
                    let plan = try #require(layoutManager.lineBreaks)
                    let line = plan.breaks[plan.breaks.count - 1 - linesUp]
                    let next = linesUp == 0 ? storage.length : plan.breaks[plan.breaks.count - linesUp]
                    let range: NSRange, typed: String
                    switch edit {
                    case "typed":
                        (range, typed) = (NSRange(location: (line + next) / 2, length: 0), "unexpectedly ")
                    case "deleted":
                        (range, typed) = (NSRange(location: next - 31, length: 30), "")
                    default:
                        // From the middle of a line 10 above, so the text's end is near only after the deletion.
                        let start = (plan.breaks[plan.breaks.count - 11 - linesUp] + plan.breaks[plan.breaks.count - 10 - linesUp]) / 2
                        (range, typed) = (NSRange(location: start, length: next - 31 - start), "")
                    }
                    // Planned before the edit lands, which keeps its own plan for the same text.
                    let edited = NSTextStorage(attributedString: storage)
                    edited.replaceCharacters(in: range, with: typed)
                    let fresh = Self.lines(of: edited, width: width, plan: LineBreakPlanner.plan(for: edited, width: width))
                    storage.replaceCharacters(in: range, with: typed)
                    let fills = Self.lines(of: edited, width: width, plan: layoutManager.lineBreaks).map { $0.width / width }
                    let least = min(LineBreakPlanner.raggedLine, fresh.map { $0.width / width }.min() ?? 1)
                    #expect(fills.allSatisfy { $0 >= least }, "seed \(seed), \(linesUp) up, \(edit): \(fills.suffix(6))")
                }
            }
        }
    }

    /// Key by key, at narrow widths, where a line well below the caret can fall short of full whatever's balanced.
    @Test(arguments: [300.0, 340.0])
    func typingFarFromTheEndMovesNoLineAboveTheCaret(width: CGFloat) throws {
        for seed in UInt64(1)...6 {
            for fraction in [0.3, 0.5] {
                let storage = NSTextStorage(string: Self.prose(2_048, seed: seed), attributes: Self.attributes)
                let (layoutManager, _) = Self.stack(storage, width: width)
                var caret = Int(Double(storage.length) * fraction)
                for key in "unexpected words " {
                    let above = try #require(layoutManager.lineBreaks).breaks.filter { $0 < caret }
                    storage.replaceCharacters(in: NSRange(location: caret, length: 0), with: String(key))
                    caret += 1
                    let after = try #require(layoutManager.lineBreaks).breaks
                    #expect(Array(after.prefix(above.count)) == above, "seed \(seed), \(fraction), at \(caret)")
                }
            }
        }
    }

    @Test(arguments: [340.0, 520.0])
    func typingFarFromTheEndMovesNoLineADozenBelowTheCaret(width: CGFloat) throws {
        for seed in UInt64(1)...6 {
            let storage = NSTextStorage(string: Self.prose(2_048, seed: seed), attributes: Self.attributes)
            let (layoutManager, _) = Self.stack(storage, width: width)
            var caret = storage.length / 4
            for key in "unexpected words " {
                let below = try #require(layoutManager.lineBreaks).breaks.filter { $0 > caret }.dropFirst(12).map { $0 + 1 }
                storage.replaceCharacters(in: NSRange(location: caret, length: 0), with: String(key))
                caret += 1
                let after = try #require(layoutManager.lineBreaks).breaks
                #expect(Array(after.suffix(below.count)) == below, "seed \(seed), at \(caret)")
            }
        }
    }

    /// The text ends on two words each over half the width, so its last line holds the second alone and stays short
    /// however it's balanced.
    @Test
    func typingNearAnEndNoBalancingFillsMovesNoLineAboveTheCaret() throws {
        let width: CGFloat = 400
        var long = "m"
        while NSAttributedString(string: long + "m", attributes: Self.attributes).size().width < width * 0.6 {
            long += "m"
        }
        let storage = NSTextStorage(string: Self.prose(2_048) + " " + long + " " + long, attributes: Self.attributes)
        let (layoutManager, _) = Self.stack(storage, width: width)
        let plan = try #require(layoutManager.lineBreaks)
        var caret = (plan.breaks[plan.breaks.count - 4] + plan.breaks[plan.breaks.count - 3]) / 2
        for key in "and the " {
            let above = try #require(layoutManager.lineBreaks).breaks.filter { $0 < caret }
            storage.replaceCharacters(in: NSRange(location: caret, length: 0), with: String(key))
            caret += 1
            #expect(Array(try #require(layoutManager.lineBreaks).breaks.prefix(above.count)) == above, "at \(caret)")
        }
    }
}
