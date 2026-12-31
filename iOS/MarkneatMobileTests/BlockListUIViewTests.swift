import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

@MainActor
struct BlockListUIViewTests {
    /// UIKit lays the scroller out at each step of a scroll, which mounts the blocks scrolled to and pools the rest.
    @Test func scrollingMountsOnlyTheBlocksNearTheView() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let source = (0..<2000).map { "Paragraph \($0) of the document." }.joined(separator: "\n\n")
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer(source)))
        view.layoutIfNeeded()

        view.contentOffset.y = view.contentSize.height / 2
        view.layoutIfNeeded()

        let middle = view.bounds.midY
        #expect(view.engine.mounted.count < 100)
        #expect(view.engine.mounted.values.contains { $0.view.frameInList.minY <= middle && $0.view.frameInList.maxY >= middle - 40 })
        #expect(view.pool.spareCount > 0)
    }

    @Test func theLoupesGestureActsAfterTheTaps() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.engine.isEditable = true
        view.canvas.followEditability()

        let names = try #require(view.canvas.gestureRecognizers).map(\.name)
        let loupe = try #require(names.firstIndex(of: "UITextInteractionNameInteractiveRefinement"))
        let tap = try #require(names.lastIndex(of: "UITextInteractionNameSingleTap"))
        #expect(loupe > tap)
        // One the swap from a read-only note's left behind would act twice.
        #expect(names.count { $0 == "UITextInteractionNameInteractiveRefinement" } == 1)
    }

    @Test func rangesOverTheSameTextAreEqual() {
        let start = DocumentPosition(index: 0, offset: 1)
        let end = DocumentPosition(index: 1, offset: 2)

        #expect(PlaceRange(start, start) == PlaceRange(start, start))
        #expect(PlaceRange(start, end) == PlaceRange(start, end))
        #expect(PlaceRange(start, start) != PlaceRange(start, end))
        #expect(PlaceRange(start, start) != PlaceRange(start, start, upstream: true))
    }

    /// A code block's lines scroll sideways in a host, which the canvas holds.
    @Test func codeScrollsSidewaysInItsHost() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let line = String(repeating: "word ", count: 40)
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer("```\n\(line)\n```\n")))
        view.layoutIfNeeded()

        let host = try #require(view.canvas.subviews.compactMap { $0 as? CodeBlockUIHost }.first { !$0.isHidden })
        #expect(host.contentSize.width > host.bounds.width)
    }

    /// A block taller than a bitmap should be draws only around what shows.
    @Test func aTallBlockDrawsOnlyAroundWhatShows() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let lines = (0..<3000).map { "Line \($0) of one paragraph" }.joined(separator: "\n")
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer(lines)))
        view.layoutIfNeeded()

        let block = try #require(view.engine.mounted.values.first?.view.textBlock)
        let drawn = try #require(block.subviews.first)
        #expect(block.bounds.height > 10000)
        #expect(drawn.frame.height <= 2 * view.bounds.height)
    }

    /// A long line of code mounted below the view draws no more than around the view either.
    @Test func aWideBlockBelowTheViewDrawsOnlyAroundIt() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 852, height: 393)
        let paragraphs = (0..<22).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let line = String(repeating: "abcdefgh ", count: 3000)
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer("\(paragraphs)\n\n```\n\(line)\n```\n")))
        view.layoutIfNeeded()

        #expect(view.engine.mounted.values.contains { $0.view.textBlock.bounds.width > 2048 })
        for block in view.engine.mounted.values {
            let drawn = try #require(block.view.textBlock.subviews.first)
            #expect(drawn.frame.width <= 2 * view.bounds.width && drawn.frame.height <= 2 * max(view.bounds.height, 2048))
        }
    }

    /// UIKit keeps the top showing as a bar's inset shrinks at the top (an iPhone rotating), which the list keeps.
    @Test func theTopStaysShownAsTheTopInsetShrinks() {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.contentInsetAdjustmentBehavior = .never
        view.contentInset.top = 100
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer((0..<200).map { "Paragraph \($0)." }.joined(separator: "\n\n"))))
        view.contentOffset.y = -100
        view.layoutIfNeeded()

        view.contentInset.top = 32
        view.contentOffset.y = -32
        view.layoutIfNeeded()

        #expect(view.contentOffset.y == -32)
    }

    /// UIKit's layout manager has no temporary attributes: the block hides what Writing Tools animates as it draws.
    @Test func writingToolsHidesWhatItAnimatesUntilItFinishes() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.addSubview(view)
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer("Pastries and trams.\n\nBelém and pastries.\n")))
        view.engine.isEditable = true
        view.layoutIfNeeded()
        let session = view.engine.writingTools
        let coordinator = try #require(view.canvas.interactions.compactMap { $0 as? UIWritingToolsCoordinator }.first)
        let context = try #require(session.makeContexts(for: .fullDocument).first)
        let block = try #require(view.engine.mounted[0]?.view.textBlock)
        let range = NSRange(location: 0, length: 8)

        session.writingToolsCoordinator(coordinator, prepareFor: .remove, for: range, in: context) {}
        #expect(block.animationLooks.map(\.0) == [range])
        var preview: UITargetedPreview?
        session.writingToolsCoordinator(coordinator, requestsPreviewFor: .remove, of: range, in: context) { preview = $0 }
        let shown = try #require(preview)
        #expect(shown.view.bounds.width > 0)
        #expect(shown.view.center == shown.target.center)
        #expect(block.animationLooks.map(\.0) == [range])
        session.writingToolsCoordinator(coordinator, finish: .remove, for: range, in: context) {}
        #expect(block.animationLooks.isEmpty)
        #expect(coordinator.preferredBehavior == .complete)
    }

    /// Only the caret: UIKit re-tints the handles and highlight a run-loop turn after a range shows.
    @Test func theCaretTakesTheAccent() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15, accent: .systemGreen))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer("One two\n")))
        view.engine.isEditable = true
        view.canvas.followEditability()
        view.layoutIfNeeded()
        let canvas = view.canvas
        _ = canvas.becomeFirstResponder()
        defer { _ = canvas.resignFirstResponder() }
        let display = try #require(canvas.selectionDisplay)

        canvas.selectedTextRange = canvas.textRange(from: canvas.beginningOfDocument, to: canvas.beginningOfDocument)
        display.layoutManagedSubviews()

        let traits = canvas.traitCollection
        #expect(display.cursorView.tintColor.resolvedColor(with: traits) == UIColor.systemGreen.resolvedColor(with: traits))
    }

    @Test func aReadOnlyCanvasHoldingNothingTakesNoKeyboardBack() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer("One two\n")))
        view.layoutIfNeeded()

        let target = view.keyboardReturn(for: view.canvas)
        _ = target.becomeFirstResponder()
        defer { _ = target.resignFirstResponder() }

        #expect(target === view)
        #expect(!view.canvas.isFirstResponder)
        #expect(!view.isFirstResponder)
    }

    @Test func aReadOnlyCanvasWithABlockSelectionTakesTheKeyboardBack() {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer("One two\n")))
        view.layoutIfNeeded()
        view.engine.selectBlocks(BlockSelection(anchor: 0, focus: 0))

        #expect(view.keyboardReturn(for: view.canvas) === view.canvas)
    }

    @Test func aReadOnlyCanvasKeepingAnEmptySelectionTakesTheKeyboardBack() {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer("One two\n")))
        view.layoutIfNeeded()
        let place = DocumentPosition(index: 0, offset: 3)
        view.engine.selection = DocumentSelection(anchor: place, focus: place)

        #expect(view.keyboardReturn(for: view.canvas) === view.canvas)
    }

    @Test func aTintAccentResolvesInTheHighlightItTints() throws {
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        let highlight = UIView()
        view.canvas.addSubview(highlight)
        highlight.tintColor = view.canvas.selectionHighlightColor

        let traits = highlight.traitCollection
        let alpha = traits.userInterfaceStyle == .dark ? 0.35 : 0.2
        #expect(highlight.tintColor.resolvedColor(with: traits) == view.tintColor.withAlphaComponent(alpha).resolvedColor(with: traits))
    }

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

    /// The view runs under the keyboard and its bar, which inset it (`KeyboardInset`).
    @Test func revealStopsAboveTheKeyboardBar() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let barWindow = UIWindow(windowScene: scene)
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = window.bounds
        window.addSubview(view)
        let bar = UIView(frame: CGRect(x: 0, y: barWindow.bounds.maxY - 300, width: barWindow.bounds.width, height: 300))
        barWindow.addSubview(bar)
        view.canvas.keyboardBar = bar
        let source = (0..<200).map { "Paragraph \($0) of the document." }.joined(separator: "\n\n")
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer(source)))
        view.layoutIfNeeded()

        let item = view.engine.index.firstItem(ofLeaf: 60)
        view.engine.reveal(item)
        view.layoutIfNeeded()

        let block = try #require(view.engine.mounted[item]?.view.frameInList)
        #expect(block.maxY <= view.bounds.maxY - 300 + 0.5)
        #expect(block.maxY > view.bounds.maxY - 300 - 40)
    }
}
