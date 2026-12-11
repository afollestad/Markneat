import AppKit
@testable import MarkneatKit
@_spi(Benchmarks) import MarkneatEditorCore
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// A list cut in two by text typed into the empty paragraph Return twice leaves, or joined again as it's deleted: its
/// items past the cut join another list (`MarkdownDocument.relabelList`), which shows them no differently.
extension EditorWindowTests {
    /// Each item past the cut keeps its block, as shown and measured, and shows the number its list counts it.
    @Test(arguments: ["1.", "-"])
    func aCutOrAJoinShowsNoItemPastItAfresh(marker: String) {
        let editing = Editing((1...8).map { "\(marker == "-" ? "-" : "\($0).") item \($0)" }.joined(separator: "\n") + "\n", height: 600)
        defer { editing.close() }
        editing.place(3, 6)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        let items = (5..<9).map { editing.list.engine.index.firstItem(ofLeaf: $0) }
        #expect(items.allSatisfy { editing.list.engine.mounted[$0] != nil && editing.list.engine.index.isMeasured($0) })
        let mounts = editing.list.statistics.mounts
        editing.type("x")
        let items1to4 = (1...4).map { "\(marker == "-" ? "-" : "\($0).") item \($0)" }.joined(separator: "\n")
        let items5to8 = (5...8).map { "\(marker == "-" ? "-" : "\($0).") item \($0)" }.joined(separator: "\n")
        #expect(editing.markdown == items1to4 + "\n\nx\n\n" + items5to8 + "\n")
        #expect(editing.list.statistics.mounts == mounts)
        #expect(items.allSatisfy { editing.list.engine.mounted[$0] != nil && editing.list.engine.index.isMeasured($0) })
        #expect(markers(editing) == (marker == "-" ? [] : Array(1...8)))
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.list.statistics.mounts == mounts)
        #expect(items.allSatisfy { editing.list.engine.mounted[$0] != nil && editing.list.engine.index.isMeasured($0) })
        #expect(markers(editing) == (marker == "-" ? [] : Array(1...8)))
        #expect(editing.document.leaves[0].containers.listItem?.listID == editing.document.leaves[5].containers.listItem?.listID)
    }

    /// Items that took other numbers while their list was cut off show the ones their list counts once it joins again,
    /// not those it showed them with before the cut.
    @Test
    func aJoinShowsTheNumbersItemsTookWhileCutOff() {
        let editing = Editing((1...8).map { "\($0). item \($0)" }.joined(separator: "\n") + "\n", height: 600)
        defer { editing.close() }
        #expect(markers(editing) == Array(1...8))
        editing.place(3, 6)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("x")
        // A new item after item 5 numbers those after it on by one.
        editing.place(5, 6)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("n")
        #expect(markers(editing) == Array(1...9))
        editing.place(4, 1)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves[0].containers.listItem?.listID == editing.document.leaves[9].containers.listItem?.listID)
        #expect(markers(editing) == Array(1...9))
    }

    /// Leaves whose list alone changed keep their blocks, but the gap above the first leaf past them follows whether two
    /// lists meet there now.
    @Test
    func theLeafPastRelabeledOnesTakesTheGapItsListsGiveIt() throws {
        let editing = Editing("Above.\n\n- a\n- b\n\n* c\n* d\n")
        defer { editing.close() }
        let lists = try (1...4).map { try #require(editing.document.leaves[$0].containers.listItem?.listID) }
        #expect(lists[1] != lists[2])
        // In points, as the index gives them.
        let pointsPerEm = editing.list.engine.index.pointsPerEm
        let paragraphGap = Double(EditorMetrics.paragraphGap) * pointsPerEm
        #expect(editing.list.engine.index.gap(ofItem: editing.list.engine.index.firstItem(ofLeaf: 3)) == paragraphGap)
        // `b` joins `c`'s list, shown no differently, after `a`, shown afresh.
        editing.list.engine.commitEdit(touching: 1) { document in
            document.rewriteContainers(in: 2..<3) { frames in
                guard case .listItem(let item) = frames[0] else {
                    return frames
                }
                return [.listItem(item.relisted(lists[2], start: nil))]
            }
        }
        let gap = editing.list.engine.index.gap(ofItem: editing.list.engine.index.firstItem(ofLeaf: 3))
        #expect(gap == BlockEstimator.gapEm(after: editing.document.leaves[2], before: editing.document.leaves[3]) * pointsPerEm)
        #expect(gap != paragraphGap)
    }

    private func markers(_ editing: Editing) -> [Int] {
        editing.list.canvas.chrome.compactMap { chrome -> Int? in
            if case .marker(let text, _, _) = chrome {
                return Int(text.dropLast())
            }
            return nil
        }.sorted()
    }
}
