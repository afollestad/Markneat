import Foundation
import Testing

@testable import MarkneatBenchmarks
@_spi(Benchmarks) @testable import MarkneatEditor

/// The scroll benchmark's layout checks over hand-made frames: what counts as an artifact, and what the view does on
/// purpose that mustn't.
@Suite
struct LayoutArtifactsTests {
    /// A mounted block: its item, and where its frame starts and how tall it is, which its slot matches, as with no gaps.
    struct Block {
        let item: Int
        let minY: CGFloat
        let height: CGFloat

        init(_ item: Int, _ minY: CGFloat, _ height: CGFloat) {
            self.item = item
            self.minY = minY
            self.height = height
        }
    }

    /// `blocks` in a 1,000-point view at `visibleTop` of a 100,000-point canvas.
    static func layout(_ blocks: [Block], visibleTop: CGFloat = 0) -> BlockListLayout {
        let items = blocks.map { block in
            BlockListLayout.Item(
                item: block.item,
                frame: CGRect(x: 0, y: block.minY, width: 700, height: block.height),
                slotTop: block.minY,
                slotBottom: block.minY + block.height,
                isMeasured: true,
                view: ObjectIdentifier(NSObject())
            )
        }
        return BlockListLayout(
            visible: CGRect(x: 0, y: visibleTop, width: 900, height: 1_000),
            documentHeight: 100_000,
            contentTop: 0,
            contentBottom: 100_000,
            items: items,
            itemCount: 1_000,
            measuredCount: 1_000
        )
    }

    /// A table's body row reaching up through the zero-height delimiter row into the header overlaps the header, though
    /// it's within half a point of the delimiter, as each step through it is.
    @Test
    func aRowReachingIntoTheHeaderThroughItsDelimiterOverlaps() {
        let layout = Self.layout([Block(0, 0, 20), Block(1, 19.6, 0), Block(2, 19.2, 20), Block(3, 39.2, 961)])
        #expect(LayoutArtifacts.check(layout, after: nil, motion: .jumped).0.overlaps == 1)
    }

    /// A body row the pixel grid puts a quarter point above its delimiter row is in place.
    @Test
    func aRowSnappedAboveItsDelimiterIsInPlace() {
        let layout = Self.layout([Block(0, 0, 20), Block(1, 20, 0), Block(2, 19.75, 20), Block(3, 39.75, 961)])
        #expect(LayoutArtifacts.check(layout, after: nil, motion: .jumped).0.total == 0)
    }

    /// A block the view keeps mounted far off screen (⌘A's last block, a selection's end) leaves no hole.
    @Test
    func aBlockKeptMountedOffScreenLeavesNoHole() {
        let layout = Self.layout([Block(0, 0, 600), Block(1, 600, 600), Block(900, 90_000, 40)])
        #expect(LayoutArtifacts.check(layout, after: nil, motion: .jumped).0.total == 0)
    }

    /// Nor does one kept mounted far above it (the caret's block, scrolled away from).
    @Test
    func aBlockKeptMountedAboveTheScreenLeavesNoHole() {
        let layout = Self.layout([Block(0, 0, 40), Block(900, 49_700, 600), Block(901, 50_300, 800)], visibleTop: 50_000)
        #expect(LayoutArtifacts.check(layout, after: nil, motion: .jumped).0.total == 0)
    }

    /// A block missing between two on screen is.
    @Test
    func aBlockMissingOnScreenIsAHole() {
        let layout = Self.layout([Block(0, 0, 400), Block(2, 600, 600)])
        #expect(LayoutArtifacts.check(layout, after: nil, motion: .jumped).0.outOfOrder == 1)
    }

    /// Through a resize, the block held still is the one the editor holds (`captureAnchor`): the first with half a point
    /// or more of its slot below the view's top by the index's exact heights. A block 0.4 points of whose slot are left
    /// but whose frame, snapped to the pixel grid, shows a whole point isn't it.
    @Test(arguments: [(200.0, 0), (210, 1)])
    func aResizeHoldsTheBlockTheEditorHolds(visibleTop: CGFloat, jumps: Int) {
        var before = Self.layout([Block(0, 50, 50.4), Block(1, 100.4, 49.6), Block(2, 150, 900)], visibleTop: 100)
        before = Self.snapping(before, item: 0, toMaxY: 101)
        // Rewrapped taller above, with the view moved to keep block 1 as far into the view as it was (at 200), or not.
        var after = Self.layout([Block(0, 120, 80.4), Block(1, 200.4, 49.6), Block(2, 250, 900)], visibleTop: visibleTop)
        after = Self.snapping(after, item: 0, toMaxY: 201)
        let checked = LayoutArtifacts.check(after, after: before, motion: .relaid)
        #expect(checked.compared)
        #expect(checked.0.anchorJumps == jumps)
    }

    /// `layout` with `item`'s frame ending at `maxY`, as the pixel grid can put it, its slot as it was.
    private static func snapping(_ layout: BlockListLayout, item: Int, toMaxY maxY: CGFloat) -> BlockListLayout {
        let items = layout.items.map { entry in
            guard entry.item == item else {
                return entry
            }
            var frame = entry.frame
            frame.size.height = maxY - frame.minY
            return BlockListLayout.Item(
                item: entry.item,
                frame: frame,
                slotTop: entry.slotTop,
                slotBottom: entry.slotBottom,
                isMeasured: entry.isMeasured,
                view: entry.view
            )
        }
        return BlockListLayout(
            visible: layout.visible,
            documentHeight: layout.documentHeight,
            contentTop: layout.contentTop,
            contentBottom: layout.contentBottom,
            items: items,
            itemCount: layout.itemCount,
            measuredCount: layout.measuredCount
        )
    }
}

/// How a run's verdict reaches whoever ran it.
@Suite
struct GatesTests {
    /// A run that misses any target exits 1, not only one with layout artifacts.
    @Test
    func aMissedTargetFailsTheRun() {
        let passed = GateResult("artifacts", 0, below: 0, inclusive: true)
        #expect(Gates.exitStatus([passed]) == 0)
        #expect(Gates.exitStatus([passed, GateResult("keystrokeP99", 9, below: 8)]) == 1)
    }

    @Test
    func theSummaryNamesOnlyMissedGates() {
        let gates = [GateResult("artifacts", 0, below: 0, inclusive: true), GateResult("keystrokeP99", 9, below: 8)]
        #expect(Gates.summary(gates) == ["FAIL  keystrokeP99: 9.0 (limit 8.0)", "1/2 gates passed"])
    }

    /// A 100 MB run keeps under three times the file's size in memory, unless it saved its frames, whose bitmaps the
    /// system holds on to.
    @Test
    func aRunSavingItsFramesIsntHeldToTheMemoryTarget() {
        var report = BenchmarkReport(
            fixture: "rich", megabytes: 100, fileMegabytes: 100, leaves: 1, items: 1,
            readMilliseconds: 0, parseMilliseconds: 0, firstPaintMilliseconds: 0, openMilliseconds: 0,
            memoryBeforeLoadMB: 0, memoryAfterLoadMB: 0, memorySettledMB: 0, memoryPeakMB: 0,
            liveHeapBeforeLoadMB: 3, liveHeapAfterLoadMB: 250, liveHeapSettledMB: 590,
            scenarios: [], artifacts: ArtifactCounts(), conditions: RunConditions()
        )
        #expect(Gates.scroll(report).first { $0.name == "memory" }?.passed == false)
        report.savedFrames = true
        #expect(!Gates.scroll(report).contains { $0.name == "memory" })
    }

    /// Each target the edit benchmark measured is held to its limit, and none it didn't measure.
    @Test
    func theEditBenchmarksTargets() {
        var report = EditBenchmark.Report(megabytes: 20, fileMegabytes: 20, conditions: RunConditions())
        report.selectAllBoldMilliseconds = 1_900
        report.replaceAllMilliseconds = 900
        report.replaceAllFindMilliseconds = 200
        report.styledSpansSaveMilliseconds = 31
        report.codeBlockStyleMilliseconds = 1_000
        report.paragraphStyleMilliseconds = 1_001
        report.paragraphStyleSaveMilliseconds = 501
        report.dividerSaveMilliseconds = 59
        report.definitionsReplaceAllMilliseconds = 1_001
        report.pasteIntoCellMilliseconds = 1_000
        report.scenarios = [
            Self.scenario("numberedList", slowest: 9),
            Self.scenario("longParagraph", slowest: 49),
            Self.scenario("outline", slowest: nil)
        ]
        let gates = Dictionary(uniqueKeysWithValues: Gates.edit(report).map { ($0.name, $0) })
        // 1 s up to 10 MB, in proportion past that; Replace All's document is its own, and finding its matches counts.
        #expect(gates["selectAllBold"]?.passed == true)
        #expect(gates["replaceAll"]?.passed == false)
        #expect(gates["definitionsReplaceAll"]?.passed == false)
        #expect(gates["definitionsReplaceAll"]?.limit == 1_000)
        #expect(gates["pasteIntoCell"]?.passed == true && gates["pasteIntoCell"]?.limit == 1_000)
        #expect(gates["styledSpansSave"]?.passed == false)
        // The rich fixture opened on a divider, as writing it out after one edit is held: 3 ms a megabyte past 10.
        #expect(gates["dividerSave"]?.passed == true)
        #expect(gates["dividerSave"]?.limit == 60)
        #expect(gates["selectAllParagraph"] == nil)
        // Code Block and Paragraph on their own small documents: 1 s, whatever the rich fixture's size; writing out the
        // paragraph Paragraph made, 500 ms.
        #expect(gates["codeBlockStyle"]?.passed == true)
        #expect(gates["codeBlockStyle"]?.limit == 1_000)
        #expect(gates["paragraphStyle"]?.passed == false)
        #expect(gates["paragraphStyle"]?.limit == 1_000)
        #expect(gates["paragraphStyleSave"]?.passed == false)
        #expect(gates["paragraphStyleSave"]?.limit == 500)
        report.paragraphStyleMilliseconds = nil
        #expect(Gates.edit(report).contains { $0.name == "paragraphStyle" } == false)
        #expect(gates["artifacts"]?.passed == true)
        // A keystroke's p99 under 8 ms, in a scenario that typed; in the long paragraph, under what TextKit allows.
        #expect(gates["numberedListKeystrokeP99"]?.passed == false)
        #expect(gates["longParagraphKeystrokeP99"]?.passed == true)
        #expect(gates["outlineKeystrokeP99"] == nil)
        report.scenarios = [Self.scenario("longParagraph", slowest: 51)]
        #expect(Gates.edit(report).first { $0.name == "longParagraphKeystrokeP99" }?.passed == false)
        // A key cutting a long list in two or joining it, within a frame.
        report.scenarios = [Self.scenario("numberedListCut", slowest: 16), Self.scenario("bulletListCut", slowest: 17)]
        let cuts = Dictionary(uniqueKeysWithValues: Gates.edit(report).map { ($0.name, $0) })
        #expect(cuts["numberedListCutKeystrokeP99"]?.passed == true)
        #expect(cuts["bulletListCutKeystrokeP99"]?.passed == false)
        // A step of a handle drag under 8 ms, however big the block.
        report.scenarios = [Self.scenario("dragTable", slowest: 7.9), Self.scenario("dragOverTable", slowest: 8.1)]
        let drags = Dictionary(uniqueKeysWithValues: Gates.edit(report).map { ($0.name, $0) })
        #expect(drags["dragTableStepP99"]?.passed == true)
        #expect(drags["dragOverTableStepP99"]?.passed == false)
        #expect(drags["dragTableKeystrokeP99"] == nil)
    }

    @Test(arguments: [
        ("segmentedParagraphFirstKey", 16.6, true), ("segmentedParagraphFirstKey", 16.8, false),
        ("segmentedParagraphAfterSave", 16.6, true), ("segmentedParagraphAfterSave", 16.8, false),
        ("segmentedParagraph", 8.1, false), ("numberedListAfterSave", 8.1, false)
    ])
    func aKeyThatStartsFromAParseHasAFrame(_ name: String, slowest: Double, passes: Bool) {
        var report = EditBenchmark.Report(megabytes: 10, fileMegabytes: 10, conditions: RunConditions())
        report.scenarios = [Self.scenario(name, slowest: slowest)]
        #expect(Gates.edit(report).first?.passed == passes)
    }

    /// A scenario of 60 keystrokes, two of them (the p99 and the max) taking `slowest` milliseconds, or of none.
    private static func scenario(_ name: String, slowest: Double?) -> ScenarioReport {
        let samples: [Double] = slowest.map { Array(repeating: 2, count: 58) + [$0, $0] } ?? []
        return ScenarioReport(
            name: name,
            frames: samples.count,
            frameMilliseconds: Percentiles(samples),
            hitchesOver8ms: 0,
            hitchesOver16ms: 0,
            mountsPerFrame: Summary([]),
            layoutsPerFrame: Summary([]),
            settleMilliseconds: nil,
            comparedFrames: 0,
            artifacts: ArtifactCounts()
        )
    }
}
