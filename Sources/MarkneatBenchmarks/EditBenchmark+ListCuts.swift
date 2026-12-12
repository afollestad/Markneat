import AppKit
@_spi(Benchmarks) import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit

/// Cutting a long list in two, and joining it again (`numberedListCut`, `bulletListCut`).
extension EditBenchmark {
    /// Return twice at the end of the middle item of a list of `listItems` items, untimed, leaving an empty paragraph
    /// that writes nothing, then a letter typed into it, which cuts the list in two, and Backspace, which joins it
    /// again, by turns.
    static func listCut(_ name: String, in markdown: String, into report: inout Report) {
        let benchmark = ScrollBenchmark(recorder: nil)
        let before = MarkdownParser.parse(SourceBuffer(markdown))
        _ = benchmark.load(before)
        let controller = EditorController()
        benchmark.list.beginEditing(with: controller)
        guard benchmark.list.placeCaret(inLeaf: listItems / 2, offset: .max) else {
            fatalError("\(name): no block took the caret")
        }
        let cuts = 30
        var lists: [Int] = []
        let scenario = benchmark.scenario(name) {
            benchmark.frame(.edited) {
                benchmark.list.pressReturn()
            }
            benchmark.frame(.edited) {
                benchmark.list.pressReturn()
            }
            benchmark.startTiming()
            for _ in 0..<cuts {
                benchmark.frame(.edited) {
                    benchmark.list.typeAtCaret("x")
                }
                lists.append(listCount(benchmark.list.shownDocument))
                benchmark.frame(.edited) {
                    benchmark.list.pressBackspace()
                }
                lists.append(listCount(benchmark.list.shownDocument))
            }
        }
        // Each letter cut the list and each Backspace joined it: keys that did neither would time nothing.
        guard lists == Array(repeating: [2, 1], count: cuts).flatMap(\.self), let shown = benchmark.list.shownDocument,
              shown.leaves.count == before.leaves.count + 1 else {
            fatalError("\(name): the keys didn't cut and join the list (\(lists))")
        }
        report.scenarios.append(scenario)
        report.artifacts += scenario.artifacts
        withExtendedLifetime(controller) {
            benchmark.window.close()
        }
    }

    /// How many lists the top-level items of `document` make.
    private static func listCount(_ document: MarkdownDocument?) -> Int {
        guard let document else {
            return 0
        }
        var lists = Set<UInt64>()
        document.leaves.forEach { leaf in
            if let list = leaf.containers.frames.first?.listItem?.listID {
                lists.insert(list)
            }
        }
        return lists.count
    }

    static func bulletList() -> String {
        (1...listItems).map { "- Item \($0) of the list" }.joined(separator: "\n") + "\n"
    }
}
