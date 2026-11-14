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

    /// The scroll benchmark's targets. A fixture with no block that takes typing (code, one paragraph) has no keystroke
    /// gate.
    static func scroll(_ report: BenchmarkReport) -> [GateResult] {
        var gates: [GateResult] = []
        let firstPaintLimit: Double = report.fileMegabytes <= 1 ? 150 : report.fileMegabytes <= 10 ? 250 : 500
        gates.append(GateResult("firstPaint", report.openMilliseconds, below: firstPaintLimit, inclusive: true))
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
        if report.fileMegabytes >= memoryGateMinimumMB {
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
            GateResult("sourceJumpToEnd", report.jumpToEndMilliseconds, below: 150, inclusive: true)
        ]
        if report.fileMegabytes >= memoryGateMinimumMB {
            let kept = report.liveHeapSettledMB - report.liveHeapBeforeLoadMB
            gates.append(GateResult("sourceMemory", kept, below: 3 * mebibytes(megabytes: report.fileMegabytes), inclusive: true))
        }
        return gates
    }

    /// A file size in decimal megabytes in the binary ones memory is reported in (`ScrollBenchmark.liveHeap()`).
    static func mebibytes(megabytes: Double) -> Double {
        megabytes * 1_000_000 / 1_048_576
    }

    /// One line per gate on standard error, so a run's verdict reads without the JSON.
    static func print(_ gates: [GateResult]) {
        for gate in gates {
            let verdict = gate.passed ? "pass" : "FAIL"
            FileHandle.standardError.write(Data("\(verdict)  \(gate.name): \(gate.actual) (limit \(gate.limit))\n".utf8))
        }
    }
}
