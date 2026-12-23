import AppKit
@_spi(Benchmarks) import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit

/// Typing in a column's widest cell near a table's top (`tableWidestCell`), and pasting thousands of paragraphs into a
/// cell (`pasteIntoCell`).
extension EditBenchmark {
    /// Typing in a column's widest cell near a table's top, or a paste of many paragraphs into a cell.
    static func table(_ scenario: String, into report: inout Report) {
        if scenario == "tableWidestCell" {
            // Narrow letters: some 470 points of them, which the cell's column still has room for in the benchmark's
            // 900-point window (about 630), so every key widens or narrows it. Past that room the column stops widening.
            let letters = (0..<60).map { String(Array("abcde ")[$0 % 6]) }
            let keys = retyping(letters, growth: letters.count)
            _ = keystrokes(scenario, in: widestCellTable(), at: (6, .max), keys: keys, growth: letters.count, into: &report)
        } else {
            report.pasteIntoCellMilliseconds = pasteIntoCell(into: &report)
        }
    }

    /// `pastedParagraphs` paragraphs pasted, from a pasteboard of the benchmark's own, at the end of a cell halfway down
    /// the table fixture: the cell takes them as lines of its text (`DocumentFragment.cellContent`).
    private static func pasteIntoCell(into report: inout Report) -> Double {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.afollestad.markneat.benchmark.\(UUID().uuidString)"))
        defer {
            pasteboard.releaseGlobally()
        }
        pasteboard.clearContents()
        let pasted = (0..<pastedParagraphs).map { "Paragraph \($0) with **bold** text." }.joined(separator: "\n\n")
        pasteboard.setString(pasted, forType: .string)
        let benchmark = ScrollBenchmark(recorder: nil)
        let document = MarkdownParser.parse(SourceBuffer(Fixtures.table(rows: 10_000)))
        _ = benchmark.load(document)
        let controller = EditorController()
        benchmark.list.beginEditing(with: controller)
        // Past the paragraph above, the header, and its delimiter row.
        let row = 3 + 5_000
        guard benchmark.list.placeCaret(inLeaf: row, offset: .max) else {
            fatalError("pasteIntoCell: no row took the caret")
        }
        let scenario = benchmark.scenario("pasteIntoCell") {
            benchmark.frame(.jumped) {}
            benchmark.startTiming()
            benchmark.frame(.edited) {
                benchmark.list.pressPaste(from: pasteboard)
            }
        }
        report.artifacts += scenario.artifacts
        guard let shown = benchmark.list.shownDocument, shown.leaves.count == document.leaves.count,
              shown.content(at: row).length > document.content(at: row).length + pasted.utf16.count / 2 else {
            fatalError("pasteIntoCell: the paragraphs didn't go into the cell")
        }
        withExtendedLifetime(controller) {
            benchmark.window.close()
        }
        return scenario.frameMilliseconds.max
    }

    /// A table of `tableRows` rows whose columns have room to widen in the window, its fourth row's last cell its
    /// column's widest (leaf 6), among the rows its columns are sized from (`BlockListEngine.sampledTableRows`): each key
    /// there resizes the column, and every row on screen with it.
    private static func widestCellTable() -> String {
        let rows = (0..<tableRows).map { $0 == 3 ? "| Row 3 | The widest value |" : "| Row \($0) | Value \($0) |" }
        return "Above the table.\n\n| Name | Value |\n|---|---|\n" + rows.joined(separator: "\n") + "\n\nBelow the table.\n"
    }
}
