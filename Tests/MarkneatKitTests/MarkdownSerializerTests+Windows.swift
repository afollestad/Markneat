import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The windows a save re-reads to check what it rewrote (`Writer.windows()`): each rewritten leaf's top-level block and
/// the blocks beside it, read apart past a size and narrowed inside a long block's containers, without missing what the
/// whole window would catch.
extension MarkdownSerializerTests {
    /// An edit deep inside one long block (an outline under one bullet) is read with the items beside it, without the
    /// bullet's indent, rather than with the whole block; and a line there that reads otherwise is still caught, a line
    /// leaving the bullet included.
    @Test
    func anEditInsideALongBlockIsReadAroundIt() {
        let markdown = "- The one bullet\n" + (1...200).map { "  - Point \($0) under it" }.joined(separator: "\n") + "\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let edited = document.replaceText(in: 0..<0, ofLeaf: 100, with: "x")
        #expect(edited)
        var writer = Self.written(document)
        let windows = writer.windows()
        #expect(windows.map(\.leaves) == [99...101])
        #expect(windows.first?.inside?.depth == 1)
        let text = String(utf8: windows.first?.inside?.text ?? [])
        #expect(text == "- Point 99 under it\n- xPoint 100 under it\n- Point 101 under it\n")
        let readBack = writer.verifyRewrittenLeaves(references: ReferenceTable())
        #expect(readBack)
        let saved = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(saved == markdown.replacingOccurrences(of: "- Point 100", with: "- xPoint 100"))

        // The edited line read as another list, a continuation of the item before, and outside the bullet.
        let line = "  - xPoint 100"
        for misread in ["  * xPoint 100", "    xPoint 100", "- xPoint 100  "] {
            var corrupted = writer
            guard let start = Self.range(of: line, in: corrupted.output) else {
                Issue.record("\(line) wasn't written")
                return
            }
            corrupted.output.replaceSubrange(start, with: Array(misread.utf8))
            let corruptedReadsBack = corrupted.verifyRewrittenLeaves(references: ReferenceTable())
            #expect(!corruptedReadsBack, "\(misread)")
        }
    }

    /// A note's reference beside an edit, with lines of spaces between the items, keeps the narrowed window: only a
    /// definition leaf there could be a note the stripped spaces would carry on.
    @Test
    func aReferenceBesideAnEditKeepsTheWindowNarrowed() {
        let points = (1...200).map { $0 == 100 ? "  - See [^1] at \($0)" : "  - Point \($0)" }
        let markdown = "- The one bullet\n" + points.joined(separator: "\n  \n") + "\n\n[^1]: A.\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let edited = document.replaceText(in: 0..<0, ofLeaf: 100, with: "x")
        #expect(edited)
        let windows = Self.written(document).windows()
        #expect(windows.map { $0.inside?.depth } == [1])
        #expect(!MarkdownSerializer.serialize(document).isReparsed)
    }

    /// Edits far apart in a block longer than windows merge to are read once each, around each: their windows, the
    /// whole block, hold one another, so they're one.
    @Test
    func editsFarApartInAVeryLongBlockAreReadOnceEach() {
        let markdown = "- The one bullet\n" + (1...1_100).map { "  - Point \($0)" }.joined(separator: "\n") + "\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let edited = [300, 800].map { document.replaceText(in: 0..<0, ofLeaf: $0, with: "x") }
        #expect(edited == [true, true])
        let windows = Self.written(document).windows()
        #expect(windows.map(\.leaves) == [299...301, 799...801])
        #expect(windows.map { $0.inside?.depth } == [1, 1])
    }

    /// A window that would reach the long block's first item or its end is read whole.
    @Test
    func editsAtALongBlocksEdgesReadItWhole() {
        let markdown = "- The one bullet\n" + (1...200).map { "  - Point \($0)" }.joined(separator: "\n") + "\n"
        for leaf in [1, 200] {
            var document = MarkdownParser.parse(SourceBuffer(markdown))
            let edited = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "x")
            #expect(edited)
            let windows = Self.written(document).windows()
            #expect(windows.map(\.leaves) == [0...200], "leaf \(leaf)")
            #expect(windows.first?.inside == nil, "leaf \(leaf)")
        }
    }

    /// Lines lose the indents of the list items they're inside, every one of which they must carry: a lazy line, or a
    /// tab (whose columns an indent could split), leaves them unread that way, as does a quote among the containers,
    /// whose lines read without their `>` could say more (a task box GFM reads only outside one).
    @Test
    func stripsOnlyLinesCarryingTheirItemsIndents() {
        let nested = MarkdownParser.parse(SourceBuffer("10. a\n    - b\n")).leaves[1].containers.frames
        #expect(Self.stripped(nested.prefix(1), "    - b\n\n      c\r\n    d") == "- b\n\n  c\r\nd")
        #expect(Self.stripped(nested.prefix(2), "      b\n\n        c\n") == "b\n\n  c\n")
        #expect(Self.stripped(nested.prefix(2), "      b\n     c\n") == nil)
        #expect(Self.stripped(nested.prefix(1), "    a\n   b\n") == nil)
        #expect(Self.stripped(nested.prefix(1), "    a\n\tb\n") == nil)
        let quoted = MarkdownParser.parse(SourceBuffer("> - a\n")).leaves[0].containers.frames
        #expect(Self.stripped(quoted.prefix(1), "> - a\n") == nil)
    }

    /// A long list in a quote is read with the quote: without its `>`, a `[ ]` line GFM reads as text there would read
    /// as a task box, and a save that wrote it as it was would read back otherwise.
    @Test
    func aLongListInAQuoteIsReadWithTheQuote() {
        let points = (1...100).map { $0 == 30 ? ">   - [ ] box \($0)" : ">   - point \($0)" }
        let markdown = (["> Quote start.", "> Before.", "> - top"] + points + ["> After one.", "> After two."]).joined(separator: "\n") + "\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let edited = document.replaceText(in: 0..<0, ofLeaf: 32, with: "x")
        #expect(edited)
        #expect(Self.written(document).windows().allSatisfy { $0.inside == nil })
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == markdown.replacingOccurrences(of: "- point 31\n", with: "- xpoint 31\n"))

        // In an item, the quote is read with the blocks beside it, inside the item.
        let quotedPoints = (1...100).map { "  >   - point \($0)" }
        let quote = ["  > Quote.", "  >", "  > More quote.", "  >", "  > - top"] + quotedPoints + ["  >", "  > Quote after.", "  >", "  > Quote end."]
        let item = (["- Item start.", "", "  Before.", ""] + quote + ["", "  After.", "", "  More after."]).joined(separator: "\n") + "\n"
        var inItem = MarkdownParser.parse(SourceBuffer(item))
        let editedInItem = inItem.replaceText(in: 0..<0, ofLeaf: 50, with: "x")
        #expect(editedInItem)
        let windows = Self.written(inItem).windows()
        #expect(windows.map(\.leaves) == [1...107])
        #expect(windows.map { $0.inside?.depth } == [1])
        #expect(!MarkdownSerializer.serialize(inItem).isReparsed)
    }

    /// Every rewritten leaf's window, its top-level block and the one beside it on each side past empty paragraphs, as a
    /// scan group by group finds it, is read whole, in a window no larger than a merged run of them needs; or the leaf
    /// is read in a window inside its containers. Over documents of lists, quotes, and runs of empty paragraphs (blank
    /// lines), edited anywhere.
    @Test
    func windowsHoldEachRewrittenLeafsWindow() {
        var generator = SeededGenerator(seed: 0xB1A4)
        var narrowedSome = false
        for step in 0..<60 {
            var blocks: [String] = []
            for index in 0..<(20 + Int.random(in: 0..<200, using: &generator)) {
                switch Int.random(in: 0..<6, using: &generator) {
                case 0: blocks.append("- item \(index)\n  - nested \(index)")
                case 1: blocks.append("> quoted \(index)\n>\n> more")
                case 2: blocks.append("1. one \(index)\n2. two")
                case 3: blocks.append("- outline \(index)\n" + (0..<90).map { "  - point \($0)" }.joined(separator: "\n"))
                default: blocks.append("Paragraph \(index).")
                }
            }
            var document = MarkdownParser.parse(SourceBuffer(blocks.joined(separator: "\n\n") + "\n"))
            for _ in 0..<(1 + step % 40) {
                let leaf = Int.random(in: 0..<document.leaves.count, using: &generator)
                switch Int.random(in: 0..<3, using: &generator) {
                case 0:
                    // Return at a block's end, then again: empty paragraphs, written as blank lines.
                    let end = document.content(at: leaf).length
                    if let made = document.split(at: DocumentPosition(index: leaf, offset: end)) {
                        _ = document.split(at: DocumentPosition(index: made, offset: 0))
                    }
                default:
                    _ = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "z")
                }
            }
            let writer = Self.written(document)
            let windows = writer.windows()
            let walked = Self.walkedWindows(of: writer)
            let largest = walked.map(\.count).max() ?? 0
            for index in writer.leaves.indices where writer.rewritten[index] {
                let own = Self.walkedWindow(of: index, in: writer)
                let held = windows.contains { $0.inside == nil && $0.leaves.contains(own.lowerBound) && $0.leaves.contains(own.upperBound) }
                let inside = windows.contains { $0.inside != nil && $0.leaves.contains(index) }
                narrowedSome = narrowedSome || inside
                #expect(held || inside, "step \(step), leaf \(index)")
            }
            for window in windows where window.inside == nil {
                #expect(window.leaves.count <= max(Writer.mergedWindowSize, largest), "step \(step)")
            }
        }
        #expect(narrowedSome)
    }

    /// The block nearest any other that shows more than blank lines (empty paragraphs), before or after it, is the one a
    /// scan finds, asked in any order: what's found is kept for every block passed over.
    @Test
    func nearestShowingBlocksMatchAScanAskedInAnyOrder() {
        var generator = SeededGenerator(seed: 0x6E0)
        for step in 0..<40 {
            var document = MarkdownParser.parse(SourceBuffer((0..<40).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"))
            for leaf in 0..<40 where Int.random(in: 0..<3, using: &generator) > 0 {
                _ = document.replaceText(in: 0..<document.content(at: leaf).length, ofLeaf: leaf, with: "")
            }
            let writer = Self.written(document)
            let groups = WindowGroups(level: 0, run: writer.leaves.indices, in: writer)
            let blank = groups.starts.indices.map { group in
                groups.range(ofGroup: group).allSatisfy { writer.leaves[$0].kind == .paragraph && writer.isBlank(writer.leaves[$0]) }
            }
            #expect(blank.contains(true) && blank.contains(false), "step \(step)")
            for _ in 0..<80 {
                let group = Int.random(in: 0..<groups.starts.count, using: &generator)
                #expect(groups.lastShowing(atOrBefore: group, in: writer) == (blank[...group].lastIndex(of: false) ?? -1), "step \(step)")
                #expect(groups.nextShowing(atOrAfter: group, in: writer) == (blank[group...].firstIndex(of: false) ?? blank.count), "step \(step)")
            }
        }
    }

    /// The writer a save of `document` checks with, its leaves written.
    private static func written(_ document: MarkdownDocument) -> Writer {
        var writer = Writer(document: document, verifiesContext: true, settlesBareLinks: true)
        writer.writeLeaves()
        return writer
    }

    private static func stripped(_ frames: ArraySlice<ContainerFrame>, _ text: String) -> String? {
        Writer.stripping(frames, from: Array(text.utf8)[...]).map { String(utf8: $0) }
    }

    private static func range(of text: String, in bytes: [UInt8]) -> Range<Int>? {
        let needle = Array(text.utf8)
        return (0...(bytes.count - needle.count)).first { bytes[$0..<($0 + needle.count)].elementsEqual(needle) }.map { $0..<($0 + needle.count) }
    }

    /// Each rewritten leaf's window as the scan over every group found it.
    private static func walkedWindows(of writer: Writer) -> [ClosedRange<Int>] {
        writer.leaves.indices.filter { writer.rewritten[$0] }.map { walkedWindow(of: $0, in: writer) }
    }

    /// Leaf `index`'s window, scanning group by group past those holding only empty paragraphs.
    private static func walkedWindow(of index: Int, in writer: Writer) -> ClosedRange<Int> {
        let leaves = writer.leaves
        let starts = leaves.indices.filter { $0 == 0 || Writer.group(of: leaves[$0 - 1], level: 0) != Writer.group(of: leaves[$0], level: 0) }
        func isBlankGroup(_ group: Int) -> Bool {
            let end = group + 1 < starts.count ? starts[group + 1] : leaves.count
            return (starts[group]..<end).allSatisfy { leaves[$0].kind == .paragraph && writer.isBlank(leaves[$0]) }
        }
        let group = starts.lastIndex { $0 <= index } ?? 0
        var lowerGroup = max(group - 1, 0)
        while lowerGroup > 0, isBlankGroup(lowerGroup) {
            lowerGroup -= 1
        }
        let lower = starts[lowerGroup] == 1 ? 0 : starts[lowerGroup]
        var upperGroup = group + 1
        while upperGroup < starts.count, isBlankGroup(upperGroup) {
            upperGroup += 1
        }
        return lower...(upperGroup + 1 < starts.count ? starts[upperGroup + 1] - 1 : leaves.count - 1)
    }
}
