import Foundation
import Testing

@testable import MarkneatKit

/// What the model reads of a file: the whole text when it fits, else an outline of all of it.
extension SummaryInputTests {
    private func input(_ text: String, budget: Int) -> SummaryInput {
        SummaryInput(document: MarkdownParser.parse(SourceBuffer(bytes: Array(text.utf8))), isCut: false, name: "Note", budget: budget)
    }

    @Test
    func aNoteThatFitsReachesTheModelWhole() {
        let text = "# Trip\n\n" + String(repeating: "We walk the old road. ", count: 12) + "\n\n```\ncode\n```\n\n- Pack light.\n"
        let model = input(text, budget: 1_000).modelText
        #expect(model == "# Trip\n" + String(repeating: "We walk the old road. ", count: 12).dropLast() + "\nPack light.")
        #expect(input("Short note. Nothing more.\n", budget: 1_000).modelText == nil)
        #expect(input(text, budget: 0).modelText == nil)
    }

    @Test
    func aLongNotesOutlineReachesItsLastHeading() throws {
        let sections = (0..<100).map { "## Part \($0)\n\nPart \($0) begins. " + String(repeating: "Filler words go here. ", count: 20) }
        let text = "Opening of the note. It goes on.\n\n" + sections.joined(separator: "\n\n") + "\n"
        let model = try #require(input(text, budget: 1_000).modelText)
        #expect(model.count <= 1_000)
        #expect(model.hasPrefix("Opening of the note. It goes on.\n"))
        #expect(model.hasSuffix("# Part 99\nPart 99 begins."))
        #expect(model.contains("# Part 5"))
    }

    /// A title over a long body leaves the outline the body's sentences, not just the first under it.
    @Test
    func aTitledNotesOutlineSamplesItsBody() throws {
        let body = (0..<60).map { "Entry \($0) tells of the day. " + String(repeating: "More filler. ", count: 10) }
        let model = try #require(input("# Journal\n\n" + body.joined(separator: "\n\n") + "\n", budget: 1_000).modelText)
        #expect(model.hasPrefix("# Journal\nEntry 0 tells of the day."))
        #expect(model.hasSuffix("\nEntry 59 tells of the day."))
        #expect(model.count > 800 && model.count <= 1_000)
    }

    /// A body of one long paragraph, soft-wrapped lines, fills the outline with its later sentences.
    @Test
    func aOneParagraphBodyFillsTheOutline() throws {
        let lines = (0..<80).map { "Line \($0) says something about the trip." }
        let model = try #require(input("# Trip\n\n" + lines.joined(separator: "\n") + "\n", budget: 1_000).modelText)
        #expect(model.hasPrefix("# Trip\nLine 0 says something about the trip."))
        #expect(model.hasSuffix("\nLine 79 says something about the trip."))
        #expect(model.count > 800 && model.count <= 1_000)
    }

    /// Without a title, the long paragraph is the opening, and its sentences past the cut fill the rest.
    @Test
    func aLongOpeningParagraphFillsTheOutline() throws {
        let lines = (0..<80).map { "Line \($0) says something, see https://example.com/s?q=\($0) for more." }
        let model = try #require(input(lines.joined(separator: "\n") + "\n", budget: 1_000).modelText)
        #expect(model.hasSuffix("\nLine 79 says something, see https://example.com/s?q=79 for more."))
        #expect(model.count > 800 && model.count <= 1_000)
        #expect(!model.contains("\nq="))
    }

    @Test
    func aLongChecklistFillsTheOutline() throws {
        let items = (0..<2_000).map { "- Item \($0)" }
        let model = try #require(input("# Groceries\n\n" + items.joined(separator: "\n") + "\n", budget: 1_000).modelText)
        #expect(model.hasSuffix("\nItem 1999"))
        #expect(model.count > 800 && model.count <= 1_000)

        func list(editing edit: String) -> String {
            "# Groceries\n\n" + (0..<300).map { "- Item \($0)" + ($0 == 151 ? edit : "") }.joined(separator: "\n") + "\n"
        }
        let digest = input(list(editing: ""), budget: 1_000).digest
        #expect(!(try #require(input(list(editing: ""), budget: 1_000).modelText)).contains("Item 151\n"))
        for length in 1...30 {
            #expect(input(list(editing: " " + String(repeating: "x", count: length)), budget: 1_000).digest == digest)
        }
    }

    /// Without headings, first sentences are sampled through the note; an edit past them keeps the digest.
    @Test
    func aNoteWithoutHeadingsIsSampledThroughout() throws {
        func note(middle: String) -> String {
            (0..<200).map { "Point \($0) is here. " + ($0 == 100 ? middle : String(repeating: "More filler. ", count: 10)) }
                .joined(separator: "\n\n") + "\n"
        }
        let long = input(note(middle: "Old words."), budget: 1_000)
        let model = try #require(long.modelText)
        #expect(model.count <= 1_000)
        #expect(model.hasPrefix("Point 0 is here."))
        #expect(model.hasSuffix("\nPoint 199 is here."))
        #expect(model.contains("\nPoint 10"))
        #expect(input(note(middle: "New words."), budget: 1_000).digest == long.digest)
    }
}
