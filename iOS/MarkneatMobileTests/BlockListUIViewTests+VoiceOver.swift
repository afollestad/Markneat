import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

extension BlockListUIViewTests {
    @Test func voiceOverReadsLinesAndHeadings() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let source = (0..<200).map { $0.isMultiple(of: 50) ? "## Part \($0 / 50)" : "Paragraph \($0)." }.joined(separator: "\n\n")
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer(source)))
        view.layoutIfNeeded()
        let canvas = view.canvas

        #expect(view.accessibilityElements?.first as? UIView === canvas)
        #expect(canvas.accessibilityContent(forLineNumber: 1) == "Paragraph 1.")
        let heading = try #require(canvas.accessibilityAttributedContent(forLineNumber: 0))
        #expect(heading.attribute(.accessibilityTextHeadingLevel, at: 0, effectiveRange: nil) as? Int == 2)
        let geometry = view.engine.columnGeometry()
        let middle = (view.engine.blockTop(ofLeaf: 3, geometry) + view.engine.blockBottom(ofLeaf: 3, geometry)) / 2
        #expect(canvas.accessibilityLineNumber(for: CGPoint(x: geometry.leading + 10, y: middle)) == 3)

        let rotor = try #require(canvas.accessibilityCustomRotors?.first)
        let predicate = UIAccessibilityCustomRotorSearchPredicate()
        predicate.searchDirection = .next
        predicate.currentItem = UIAccessibilityCustomRotorItemResult(targetElement: canvas, targetRange: nil)
        var found: [String] = []
        while let item = rotor.itemSearchBlock(predicate), let range = item.targetRange {
            found.append(canvas.text(in: range) ?? "")
            predicate.currentItem = item
        }
        #expect(found == ["Part 0", "Part 1", "Part 2", "Part 3"])
        #expect(canvas.accessibilityPageContent()?.contains("Part 3") == true)
        predicate.searchDirection = .previous
        let back = try #require(rotor.itemSearchBlock(predicate)?.targetRange)
        #expect(canvas.text(in: back) == "Part 2")

        view.engine.scroll(toLeaf: 101)
        view.layoutIfNeeded()
        predicate.searchDirection = .next
        predicate.currentItem = UIAccessibilityCustomRotorItemResult(targetElement: canvas, targetRange: nil)
        let fromScreen = try #require(rotor.itemSearchBlock(predicate)?.targetRange)
        #expect(canvas.text(in: fromScreen) == "Part 3")
    }

    /// With a paragraph taller than the screen, code in segments, a screen that grows while a page is read, and a last
    /// page that can't scroll its first block to the top.
    @Test func readAllsPagesReadTheNoteOnce() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.contentInset = UIEdgeInsets(top: 60, left: 0, bottom: 90, right: 0)
        let long = Array(repeating: "Words in one long paragraph.", count: 200).joined(separator: " ")
        let code = "```\n" + (0..<4_000).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```"
        let source = (0..<100).map { index in
            [40: long, 60: code][index] ?? (index.isMultiple(of: 7) ? "## Part \(index)" : "Paragraph \(index).")
        }.joined(separator: "\n\n")
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer(source)))
        view.layoutIfNeeded()
        let canvas = view.canvas
        var posted: [UIAccessibility.Notification] = []
        canvas.voiceOver.post = { posted.append($0) }

        var pages = [try #require(canvas.accessibilityPageContent())]
        view.frame.size.height = 1_000
        view.layoutIfNeeded()
        while pages.count < 100, canvas.accessibilityScroll(.next) {
            pages.append(try #require(canvas.accessibilityPageContent()))
        }

        let document = try #require(view.engine.document)
        let text = DocumentText(document)
        #expect(view.engine.index.count > document.leaves.count)
        #expect(pages.count > 5)
        #expect(pages.joined() == text.string(in: 0..<text.length))
        #expect(posted == Array(repeating: .pageScrolled, count: pages.count - 1))
    }

    @Test func readAllComingFromTheToolbarTakesTheRestInItsOneTurn() throws {
        let view = paragraphs(200)
        let canvas = view.canvas
        let first = try #require(canvas.accessibilityPageContent())
        canvas.accessibilityElementDidBecomeFocused()

        #expect(canvas.accessibilityScroll(.next))

        // VoiceOver asks twice after a turn.
        let asked = [canvas.accessibilityPageContent(), canvas.accessibilityPageContent()]
        let text = DocumentText(try #require(view.engine.document))
        #expect(asked == Array(repeating: text.string(in: first.utf16.count..<text.length), count: 2))
        #expect(!canvas.accessibilityScroll(.next))
    }

    @Test func aChangeUnderTheFirstPageStillLeavesTheRestToTheOneTurn() throws {
        let view = paragraphs(200)
        let canvas = view.canvas
        _ = canvas.accessibilityPageContent()
        canvas.accessibilityElementDidBecomeFocused()
        view.engine.setDocument(document(200, after: "Synced in."))
        view.layoutIfNeeded()

        #expect(canvas.accessibilityScroll(.next))

        let page = try #require(canvas.accessibilityPageContent())
        let text = DocumentText(try #require(view.engine.document))
        #expect(text.string(in: 0..<text.length).hasSuffix(page))
    }

    @Test func readAllStartingOnTheNoteTurnsToWhatShows() throws {
        let view = paragraphs(200)
        let canvas = view.canvas
        _ = canvas.accessibilityPageContent()
        canvas.accessibilityElementDidBecomeFocused()
        _ = canvas.accessibilityPageContent()

        #expect(canvas.accessibilityScroll(.next))

        #expect(canvas.accessibilityPageContent() == canvas.accessibilityValue)
    }

    @Test func aHugeNotesRestComesInPartsWithNothingUnread() throws {
        let view = paragraphs(7_000)
        let canvas = view.canvas
        var pages = [try #require(canvas.accessibilityPageContent())]
        canvas.accessibilityElementDidBecomeFocused()
        while pages.count < 100, canvas.accessibilityScroll(.next) {
            pages.append(try #require(canvas.accessibilityPageContent()))
        }

        let text = DocumentText(try #require(view.engine.document))
        #expect(pages.count > 2)
        #expect(pages.joined() == text.string(in: 0..<text.length))
    }

    @Test func aViewGrownNearTheEndLeavesNothingUnread() throws {
        let view = paragraphs(60)
        let canvas = view.canvas
        var pages = [try #require(canvas.accessibilityPageContent())]
        #expect(canvas.accessibilityScroll(.next))
        pages.append(try #require(canvas.accessibilityPageContent()))
        let top = view.contentOffset.y
        view.frame.size.height = 1_200
        view.layoutIfNeeded()
        #expect(view.contentOffset.y < top)

        #expect(canvas.accessibilityScroll(.next))

        pages.append(try #require(canvas.accessibilityPageContent()))
        let text = DocumentText(try #require(view.engine.document))
        #expect(pages.joined() == text.string(in: 0..<text.length))
    }

    @Test func aViewWidenedPartwayIntoABlockLeavesNothingUnread() throws {
        let view = paragraphs(60, after: Array(repeating: "Words in one long paragraph.", count: 40).joined(separator: " "))
        view.contentOffset.y = 400
        let page = try #require(view.canvas.accessibilityPageContent())
        view.frame.size.width = 900
        view.layoutIfNeeded()
        #expect(view.engine.topPlace()?.leaf == 1)

        #expect(view.canvas.accessibilityScroll(.next))

        let next = try #require(view.canvas.accessibilityPageContent())
        let text = DocumentText(try #require(view.engine.document))
        #expect(text.string(in: 0..<text.length).contains(page + next))
    }

    @Test(arguments: [true, false]) func aLastPageComeBackToIsReadWhole(afterScrolling: Bool) throws {
        let view = paragraphs(60)
        let canvas = view.canvas
        repeat {
            _ = canvas.accessibilityPageContent()
        } while canvas.accessibilityScroll(.next) && view.contentOffset.y < view.engine.scrollLimits.upper - 0.5
        let shown = try #require(canvas.accessibilityValue)
        let last = try #require(canvas.accessibilityPageContent())
        #expect(shown.hasSuffix(last))
        #expect(shown.count > last.count)

        if afterScrolling {
            view.contentOffset.y -= 1
        } else {
            canvas.accessibilityElementDidLoseFocus()
        }

        #expect(canvas.accessibilityPageContent() == canvas.accessibilityValue)
    }

    @Test(arguments: [(100, UIAccessibilityCustomRotor.Direction.next), (20, .previous)])
    func thePageAfterAHeadingTheRotorFoundFollowsWhatShows(at heading: Int, direction: UIAccessibilityCustomRotor.Direction) throws {
        let view = paragraphs(200, heading: heading)
        let canvas = view.canvas
        _ = canvas.accessibilityPageContent()
        #expect(canvas.accessibilityScroll(.next))
        _ = canvas.accessibilityPageContent()
        let page = view.contentOffset.y
        let predicate = UIAccessibilityCustomRotorSearchPredicate()
        predicate.searchDirection = direction
        predicate.currentItem = UIAccessibilityCustomRotorItemResult(targetElement: canvas, targetRange: nil)
        _ = canvas.accessibilityCustomRotors?.first?.itemSearchBlock(predicate)
        #expect(view.contentOffset.y != page)

        #expect(try nextPageFollowsWhatShows(in: view))
    }

    @Test func thePageAfterScrollingBackAScreenFollowsWhatShows() throws {
        let view = paragraphs(200)
        let canvas = view.canvas
        _ = canvas.accessibilityPageContent()
        #expect(canvas.accessibilityScroll(.next))
        _ = canvas.accessibilityPageContent()
        view.contentOffset.y -= view.bounds.height

        #expect(try nextPageFollowsWhatShows(in: view))
    }

    @Test func thePageAfterScrollingBackInATallBlockFollowsWhatShows() throws {
        let view = paragraphs(60, after: Array(repeating: "Words in one long paragraph.", count: 400).joined(separator: " "))
        view.engine.scroll(toLeaf: 1)
        view.layoutIfNeeded()
        view.contentOffset.y -= 300
        _ = view.canvas.accessibilityPageContent()
        view.contentOffset.y -= view.bounds.height
        #expect(view.engine.topPlace()?.leaf == 0)

        #expect(try nextPageFollowsWhatShows(in: view))
    }

    @Test func thePageAfterAChangeToTheNoteStartsABlock() throws {
        let view = paragraphs(200)
        let canvas = view.canvas
        _ = canvas.accessibilityPageContent()
        view.engine.setDocument(document(200, after: "Longer than it was as the page was read."))
        view.layoutIfNeeded()

        #expect(canvas.accessibilityScroll(.next))

        #expect(canvas.accessibilityPageContent()?.hasPrefix("Paragraph") == true)
    }

    private func nextPageFollowsWhatShows(in view: BlockListUIView) throws -> Bool {
        let shown = try #require(view.canvas.accessibilityValue)
        #expect(view.canvas.accessibilityScroll(.next))
        let next = try #require(view.canvas.accessibilityPageContent())
        let text = DocumentText(try #require(view.engine.document))
        return text.string(in: 0..<text.length).contains(shown + next)
    }

    private func document(_ count: Int, after first: String? = nil, heading: Int? = nil) -> MarkdownDocument {
        let blocks = (0..<count).map { $0 == heading ? "## Heading" : "Paragraph \($0)." }
        return MarkdownParser.parse(SourceBuffer(([first].compactMap(\.self) + blocks).joined(separator: "\n\n")))
    }

    private func paragraphs(_ count: Int, after first: String? = nil, heading: Int? = nil) -> BlockListUIView {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.engine.setDocument(document(count, after: first, heading: heading))
        view.layoutIfNeeded()
        return view
    }
}
