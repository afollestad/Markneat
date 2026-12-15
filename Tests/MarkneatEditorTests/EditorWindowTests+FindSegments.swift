import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Find in a block long enough to show as segments, one list item each.
extension EditorWindowTests {
    nonisolated static let longBlocks = zip(
        ["```\n" + (0..<2_000).map { "line \($0)" }.joined(separator: "\n") + "\n```", (0..<60_000).map { "w\($0)" }.joined(separator: " ")],
        ["line 1990", "w59900"]
    )

    @Test(arguments: longBlocks)
    func aMatchPastALongBlocksFirstSegmentShowsWhereItIs(block: String, word: String) throws {
        let editing = Editing("Intro.\n\n" + block + "\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        let segments = try #require(list.engine.segmented[editing.document.leaves[1].id])
        let range = Self.match(word, inLeaf: 1, editing)
        list.findClient.selectedRanges = [NSValue(range: range)]
        list.findClient.scrollRangeToVisible(range)
        list.engine.tileBlocks()
        let local = range.location - DocumentText(editing.document).start(ofLeaf: 1)
        let segment = (0..<segments.segmentCount).last { segments.utf16Offset(ofSegment: $0) <= local } ?? 0
        #expect(segment > 0)
        let item = list.engine.index.firstItem(ofLeaf: 1) + segment
        let view = try #require(list.engine.mounted[item]?.view.textBlock)
        let start = local - segments.utf16Offset(ofSegment: segment)
        #expect((view.string as NSString).substring(with: NSRange(location: start, length: range.length)) == word)
        let window = try #require(view.window)
        let onScreen = view.firstRect(forCharacterRange: NSRange(location: start, length: range.length), actualRange: nil)
        let rect = list.contentView.convert(window.convertFromScreen(onScreen), from: nil)
        let shown = list.contentView.bounds
        // Scrolling snaps to whole points, which can leave the match a fraction past the edge it was scrolled to.
        #expect(rect.minY >= shown.minY + list.contentView.contentInsets.top - 1 && rect.maxY <= shown.maxY + 1)
    }

    /// The find indicator and highlights mark the match in its segment's view, not the whole block.
    @Test(arguments: longBlocks)
    func aMatchInALongBlocksLaterSegmentIsMarkedAlone(block: String, word: String) throws {
        let editing = Editing("Intro.\n\n" + block + "\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        let range = Self.match(word, inLeaf: 1, editing)
        list.findClient.selectedRanges = [NSValue(range: range)]
        list.findClient.scrollRangeToVisible(range)
        list.engine.tileBlocks()
        let (view, shown) = list.findContentView(at: range.location)
        let segment = try #require(view as? TextBlockView)
        #expect(list.engine.item(of: segment) != list.engine.index.firstItem(ofLeaf: 1))
        #expect(NSLocationInRange(range.location, shown) && NSMaxRange(range) <= NSMaxRange(shown))
        let local = NSRange(location: range.location - shown.location, length: range.length)
        #expect((segment.string as NSString).substring(with: local) == word)
        let rects = try #require(list.findRects(for: range)).map(\.rectValue)
        let font = try #require(segment.font)
        let line = try #require(segment.layoutManager?.defaultLineHeight(for: font))
        #expect(!rects.isEmpty && rects.allSatisfy { $0.height < line * 2 })
    }

    @Test(arguments: [2_000, 300])
    func findingAMatchInSightInATallBlockDoesntScroll(lines: Int) throws {
        let code = (0..<lines).map { "line \($0)" }.joined(separator: "\n")
        let editing = Editing("Intro.\n\n```\n" + code + "\n```\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        #expect((list.engine.segmented[editing.document.leaves[1].id] != nil) == (lines > 400))
        func find(_ word: String) {
            let range = Self.match(word, inLeaf: 1, editing)
            list.findClient.selectedRanges = [NSValue(range: range)]
            list.findClient.scrollRangeToVisible(range)
            list.engine.tileBlocks()
        }
        find("line \(lines - 10)")
        let shown = list.contentView.bounds.minY
        find("line \(lines - 15)")
        #expect(abs(list.contentView.bounds.minY - shown) < 0.5)
    }
}
