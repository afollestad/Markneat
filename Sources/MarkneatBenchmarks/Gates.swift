import Foundation

/// One of Markneat's performance targets (`DEVELOPMENT.md`, Benchmarks), checked against a run: `actual` must stay
/// below `limit`, or at most reach it where the target is inclusive.
struct GateResult: Codable {
    var name: String
    var actual: Double
    var limit: Double
    var passed: Bool

    init(_ name: String, _ actual: Double, below limit: Double, inclusive: Bool = false) {
        self.name = name
        self.actual = Percentiles.round(actual)
        self.limit = limit
        passed = inclusive ? actual <= limit : actual < limit
    }
}

enum Gates {
    /// Documents smaller than this aren't held to the memory target: the view's own costs that don't grow with the
    /// document (its window, fonts, the figures and blocks on screen) would be much of what's measured.
    static let memoryGateMinimumMB = 50.0

    /// The scroll benchmark's targets. A fixture with nothing to type in but segments (code, one paragraph) has no keystroke
    /// gate.
    static func scroll(_ report: BenchmarkReport) -> [GateResult] {
        var gates: [GateResult] = []
        let firstPaintLimit: Double = report.fileMegabytes <= 1 ? 150 : report.fileMegabytes <= 10 ? 250 : 500
        gates.append(GateResult("firstPaint", report.openMilliseconds, below: firstPaintLimit, inclusive: true))
        // `firstPaint` times only a previewed file's start: showing the whole is a frame of its own.
        if let restShown = report.restShownMilliseconds {
            gates.append(GateResult("restShown", restShown, below: firstPaintLimit, inclusive: true))
        }
        let scenarios = Dictionary(report.scenarios.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        if let typing = scenarios["typing"], typing.frames > 0 {
            gates.append(GateResult("keystrokeP99", typing.frameMilliseconds.p99, below: 8))
        }
        for name in ["steadyScroll", "fling", "scrollBackUp"] {
            if let scenario = scenarios[name] {
                gates.append(GateResult("\(name)P99", scenario.frameMilliseconds.p99, below: 8.3))
            }
        }
        if let steady = scenarios["steadyScroll"] {
            gates.append(GateResult("steadyScrollMax", steady.frameMilliseconds.max, below: 16.7, inclusive: true))
        }
        for name in ["liveResize", "panelToggles", "textSizeChanges", "appearanceChanges"] {
            if let scenario = scenarios[name] {
                gates.append(GateResult("\(name)Max", scenario.frameMilliseconds.max, below: 33, inclusive: true))
            }
        }
        if let jumps = scenarios["documentJumps"] {
            gates.append(GateResult("documentJumpMax", jumps.frameMilliseconds.max, below: 150, inclusive: true))
        }
        // 30 ms up to 10 MB, in proportion past that.
        if let serialize = report.serializeAfterEditMilliseconds {
            gates.append(GateResult("serializeAfterEdit", serialize, below: max(30, 3 * report.fileMegabytes)))
        }
        if report.fileMegabytes >= memoryGateMinimumMB, !report.savedFrames {
            let kept = report.liveHeapSettledMB - report.liveHeapBeforeLoadMB
            gates.append(GateResult("memory", kept, below: 3 * mebibytes(megabytes: report.fileMegabytes), inclusive: true))
        }
        gates.append(GateResult("artifacts", Double(report.artifacts.total), below: 0, inclusive: true))
        return gates
    }

    /// Source mode's targets.
    static func source(_ report: SourceBenchmark.Report) -> [GateResult] {
        var gates = [
            GateResult("sourceKeystrokeP99", report.keystrokeMilliseconds.p99, below: 8),
            GateResult("sourceToggle", report.toggleMilliseconds, below: 1_000, inclusive: true),
            GateResult("sourceJumpToEnd", report.jumpToEndMilliseconds, below: 150, inclusive: true),
            GateResult("sourceJumpToEndAfterEdit", report.jumpToEndAfterEditMilliseconds, below: 150, inclusive: true),
            GateResult("sourceCaretValidation", report.commands.caretValidationMilliseconds, below: 8),
            GateResult("sourceSelectAllValidation", report.commands.selectAllValidationMilliseconds, below: 8)
        ]
        // As the rendered view's commands over the whole document (`edit(_:)`).
        let commandLimit = 1_000 * max(1, report.fileMegabytes / 10)
        let commands = [
            ("sourceSelectAllBold", report.commands.selectAllBoldMilliseconds),
            ("sourceUndoBold", report.commands.undoBoldMilliseconds),
            ("sourceSelectAllParagraph", report.commands.selectAllParagraphMilliseconds)
        ]
        for (name, time) in commands {
            gates.append(GateResult(name, time, below: commandLimit, inclusive: true))
        }
        if report.fileMegabytes >= memoryGateMinimumMB {
            let kept = report.liveHeapSettledMB - report.liveHeapBeforeLoadMB
            gates.append(GateResult("sourceMemory", kept, below: 3 * mebibytes(megabytes: report.fileMegabytes), inclusive: true))
        }
        return gates
    }

    /// The edit benchmark's targets (`EditBenchmark`): a keystroke, or a step of a handle drag, under 8 ms however long
    /// its list or the block dragged, a command over the whole document within 1 s up to 10 MB (in proportion past
    /// that), and a save under 30 ms (the rich fixture's, opened on a divider, as `serializeAfterEdit`'s: 3 ms a megabyte
    /// past 10). A keystroke in the 250 KB paragraph is held under `longParagraphKeystroke`:
    /// TextKit lays the whole paragraph out again on each, taking ~38 ms by itself there. A key that cuts a list in two or
    /// joins it again is held under `listCutKeystroke`, and the first key in a paragraph shown in segments, and
    /// the first after a save, under `reparsedKeystroke`. Code Block and Paragraph on their long blocks, each a small
    /// document of its own, are held to 1 s, and writing out the paragraph Paragraph made, all of it afresh, to 500 ms.
    static func edit(_ report: EditBenchmark.Report) -> [GateResult] {
        var gates = report.scenarios.filter { $0.frames > 0 }.map { scenario in
            if scenario.name.hasPrefix("drag") {
                return GateResult("\(scenario.name)StepP99", scenario.frameMilliseconds.p99, below: 8)
            }
            let limit = switch scenario.name {
            case "longParagraph": longParagraphKeystroke
            case "numberedListCut", "bulletListCut": listCutKeystroke
            case "segmentedParagraphFirstKey", "segmentedParagraphAfterSave": reparsedKeystroke
            default: 8.0
            }
            return GateResult("\(scenario.name)KeystrokeP99", scenario.frameMilliseconds.p99, below: limit)
        }
        let commandLimit = 1_000 * max(1, (report.fileMegabytes ?? 0) / 10)
        let commands = [
            ("selectAllParagraph", report.selectAllParagraphMilliseconds, commandLimit),
            ("selectAllBold", report.selectAllBoldMilliseconds, commandLimit),
            ("selectAllCopy", report.selectAllCopyMilliseconds, commandLimit),
            ("replaceAll", report.replaceAllMilliseconds.map { $0 + (report.replaceAllFindMilliseconds ?? 0) }, 1_000),
            ("segmentedReplaceAll", report.segmentedReplaceAllMilliseconds, 1_000),
            // Each link reads its address again, through cmark, as one replaced alone does.
            ("segmentedReplaceAllLinks", report.segmentedReplaceAllLinksMilliseconds, 2_500),
            ("definitionsReplaceAll", report.definitionsReplaceAllMilliseconds, 1_000),
            ("pasteIntoCell", report.pasteIntoCellMilliseconds, 1_000),
            ("codeBlockStyle", report.codeBlockStyleMilliseconds, 1_000),
            ("paragraphStyle", report.paragraphStyleMilliseconds, 1_000),
            // Writing a paragraph of some 18,000 spans afresh, not a save after one edit.
            ("paragraphStyleSave", report.paragraphStyleSaveMilliseconds, 500)
        ]
        for case let (name, time?, limit) in commands {
            gates.append(GateResult(name, time, below: limit, inclusive: true))
        }
        let saves = [
            ("numberedListSave", report.numberedListSaveMilliseconds),
            ("outlineSave", report.outlineSaveMilliseconds),
            ("styledSpansSave", report.styledSpansSaveMilliseconds)
        ]
        for case let (name, time?) in saves {
            gates.append(GateResult(name, time, below: 30))
        }
        if let save = report.dividerSaveMilliseconds {
            // As `serializeAfterEdit`'s, over the same file.
            gates.append(GateResult("dividerSave", save, below: max(30, 3 * (report.fileMegabytes ?? 0))))
        }
        gates.append(GateResult("artifacts", Double(report.artifacts.total), below: 0, inclusive: true))
        return gates
    }

    /// TextKit's own relayout of a 250 KB styled paragraph, ~38 ms, and Markneat's few milliseconds on top.
    static let longParagraphKeystroke = 50.0

    /// A frame, for a key that cuts a list in two or joins it again (`EditBenchmark.listCut`): its list's items past
    /// the cut join another list, each rewritten in the model (`MarkdownDocument.relabelList`), some 0.4 µs an item,
    /// 20,000 here. It comes once as a paragraph between two items is begun or emptied, not with each key typed in it.
    static let listCutKeystroke = 16.7

    /// A frame, for a key in a very long paragraph that starts from content parsed off the main actor before it, which
    /// comes once a save: ~6 ms, and AppKit's drawing, which takes ~4 ms longer right after a save.
    static let reparsedKeystroke = 16.7

    /// A file size in decimal megabytes in the binary ones memory is reported in (`ScrollBenchmark.liveHeap()`).
    static func mebibytes(megabytes: Double) -> Double {
        megabytes * 1_000_000 / 1_048_576
    }

    /// Frames with jumps `summary` prints: a layout that broke outright can jump in every one.
    static let printedJumpFrames = 10

    /// A line per gate missed, `scenarios`' jumps under `artifacts`, then how many passed: a run's verdict without its
    /// report.
    static func summary(_ gates: [GateResult], scenarios: [ScenarioReport] = []) -> [String] {
        let missed = gates.filter { !$0.passed }
        let lines = missed.flatMap { gate in
            ["FAIL  \(gate.name): \(gate.actual) (limit \(gate.limit))"] + (gate.name == "artifacts" ? jumpLines(scenarios) : [])
        }
        return lines + ["\(gates.count - missed.count)/\(gates.count) gates passed"]
    }

    private static func jumpLines(_ scenarios: [ScenarioReport]) -> [String] {
        let lines = scenarios.flatMap { scenario in
            // A scrolled frame can have a jump for each block on screen.
            Dictionary(grouping: scenario.jumps ?? [], by: \.frame).sorted { $0.key < $1.key }.map { _, jumps in
                "      \(scenario.name) \(jumps[0].summary)" + (jumps.count > 1 ? ", with \(jumps.count - 1) more on screen" : "")
            }
        }
        let rest = lines.count - printedJumpFrames
        return lines.prefix(printedJumpFrames) + (rest > 0 ? ["      and \(rest) more frames in the report"] : [])
    }

    /// The process's exit status for a run held to `gates`: 1 when any failed, so a script or a person running it can
    /// tell a miss without reading the report.
    static func exitStatus(_ gates: [GateResult]) -> Int32 {
        gates.allSatisfy(\.passed) ? 0 : 1
    }
}
