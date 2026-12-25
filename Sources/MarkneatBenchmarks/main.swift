import AppKit
import Foundation
@_spi(Benchmarks) import MarkneatEditor
import MarkneatKit

/// The arguments of `MarkneatBenchmarks` (`usage`), run by `scripts/desktop/benchmark.sh`. It writes a JSON report to
/// DIR, with frames when asked for, and exits 1 when the run misses any of its targets (`Gates`) or can't write the
/// report, 2 on arguments it doesn't take.
struct Options {
    static let usage = """
        usage: MarkneatBenchmarks scroll [--size MB] [--fixture rich|code|paragraph|table] [--scenario NAME] [--frames] [--output DIR]
               MarkneatBenchmarks source [--size MB] [--output DIR]
               MarkneatBenchmarks edit [--size MB] [--scenario NAME] [--output DIR]
        """

    var command: String
    var megabytes = 10
    var fixture = "rich"
    var frames = false
    /// Only this scenario of the scroll or edit benchmark, when set.
    var scenario: String?
    var output = URL(fileURLWithPath: ".build/benchmarks", isDirectory: true)

    init(_ arguments: [String]) throws {
        // `fixture` is the scroll benchmark's own: it writes the fixture's file from a process of its own (`Fixtures.file`).
        guard let command = arguments.first, ["scroll", "source", "edit", "fixture"].contains(command) else {
            throw UsageError()
        }
        self.command = command
        var remaining = arguments.dropFirst()
        while let argument = remaining.popFirst() {
            switch argument {
            case "--size":
                let value = try Int(remaining.popFirst() ?? "").orThrow()
                guard value > 0 else {
                    throw UsageError()
                }
                megabytes = value
            case "--fixture":
                let value = try remaining.popFirst().orThrow()
                guard ["rich", "code", "paragraph", "table"].contains(value) else {
                    throw UsageError()
                }
                fixture = value
            case "--scenario":
                let value = try remaining.popFirst().orThrow()
                guard (command == "edit" ? EditBenchmark.scenarioNames : ScrollBenchmark.scenarioNames).contains(value) else {
                    throw UsageError()
                }
                scenario = value
            case "--frames":
                frames = true
            case "--output":
                output = URL(fileURLWithPath: try remaining.popFirst().orThrow(), isDirectory: true)
            default:
                throw UsageError()
            }
        }
        // Only the scroll benchmark has fixtures to choose among and frames to save, and source mode no scenarios: an
        // option a benchmark would ignore is refused rather than run without.
        switch command {
        case "source":
            guard fixture == "rich", !frames, scenario == nil else {
                throw UsageError()
            }
        case "edit":
            guard fixture == "rich", !frames else {
                throw UsageError()
            }
        default:
            break
        }
    }
}

struct UsageError: Error {}

extension Optional {
    func orThrow() throws -> Wrapped {
        guard let self else {
            throw UsageError()
        }
        return self
    }
}

@MainActor
func runScroll(_ options: Options) -> (name: String, report: BenchmarkReport) {
    let name = "scroll-\(options.fixture)-\(options.megabytes)mb"
    let conditions = RunConditions.now()
    let recorder = options.frames ? FrameRecorder(directory: options.output.appendingPathComponent("\(name)-frames", isDirectory: true)) : nil
    let benchmark = ScrollBenchmark(recorder: recorder)
    // The fixture goes to a file, and its string goes, so the document is opened, and costs memory, as one from disk.
    let file = Fixtures.file(for: options)
    let memoryBeforeLoad = ScrollBenchmark.memoryFootprint()
    let liveBeforeLoad = ScrollBenchmark.liveHeap()
    let open = benchmark.open(file.url)
    // Read already; gone now rather than at the end, which an interrupted run never reaches.
    try? FileManager.default.removeItem(at: file.url)
    let memoryAfterLoad = ScrollBenchmark.memoryFootprint()
    let liveAfterLoad = ScrollBenchmark.liveHeap()
    let scenarios = benchmark.runAll(only: options.scenario)
    let serialize = options.fixture == "rich" ? ScrollBenchmark.serializeAfterEdit(open.document) : nil
    // Drawing a frame every 8 ms leaves buffers the run loop frees once idle; what stays after that is what the view holds.
    ScrollBenchmark.pump(until: DispatchTime.now().uptimeNanoseconds + 3_000_000_000)
    var report = BenchmarkReport(
        fixture: options.fixture,
        megabytes: options.megabytes,
        fileMegabytes: Percentiles.round(Double(file.bytes) / 1_000_000),
        leaves: open.document.leaves.count,
        items: benchmark.list.layoutSnapshot().itemCount,
        readMilliseconds: Percentiles.round(open.read),
        parseMilliseconds: Percentiles.round(open.parse),
        firstPaintMilliseconds: Percentiles.round(open.firstPaint),
        openMilliseconds: Percentiles.round(open.read + open.parse + open.firstPaint),
        restParseMilliseconds: open.restParse.map(Percentiles.round),
        restShownMilliseconds: open.restShown.map(Percentiles.round),
        serializeAfterEditMilliseconds: serialize.map(Percentiles.round),
        memoryBeforeLoadMB: memoryBeforeLoad,
        memoryAfterLoadMB: memoryAfterLoad,
        memorySettledMB: ScrollBenchmark.memoryFootprint(),
        memoryPeakMB: ScrollBenchmark.memoryFootprint(peak: true),
        liveHeapBeforeLoadMB: liveBeforeLoad,
        liveHeapAfterLoadMB: liveAfterLoad,
        liveHeapSettledMB: ScrollBenchmark.liveHeap(),
        savedFrames: options.frames,
        scenarios: scenarios,
        artifacts: scenarios.map(\.artifacts).reduce(ArtifactCounts(), +),
        conditions: conditions.merged(with: .now())
    )
    report.gates = Gates.scroll(report)
    return (name, report)
}

/// Ends a run: its report to `<name>.json` in `directory`, and to standard output the gates it missed, how many passed,
/// and where the report is. The file is the report's only copy, so a run that can't write it fails.
func finish<Report: Encodable>(
    _ report: Report,
    named name: String,
    conditions: RunConditions,
    gates: [GateResult],
    scenarios: [ScenarioReport] = [],
    in directory: URL
) -> Never {
    conditions.print()
    print(Gates.summary(gates, scenarios: scenarios).joined(separator: "\n"))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let file = directory.appendingPathComponent("\(name).json")
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(report).write(to: file)
    } catch {
        FileHandle.standardError.write(Data("error: couldn't write \(file.path): \(error.localizedDescription)\n".utf8))
        exit(1)
    }
    print("report: \(file.path)")
    exit(Gates.exitStatus(gates))
}

let options: Options
do {
    options = try Options(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data("\(Options.usage)\n".utf8))
    exit(2)
}

if options.command == "fixture" {
    Fixtures.write(for: options)
    exit(0)
}
NSApplication.shared.setActivationPolicy(.prohibited)
switch options.command {
case "source":
    let report = SourceBenchmark.run(megabytes: options.megabytes)
    finish(report, named: "source-\(options.megabytes)mb", conditions: report.conditions, gates: report.gates, in: options.output)
case "edit":
    let report = EditBenchmark.run(megabytes: options.megabytes, only: options.scenario)
    finish(report, named: "edit-\(options.megabytes)mb", conditions: report.conditions, gates: report.gates, in: options.output)
default:
    let scroll = runScroll(options)
    let report = scroll.report
    finish(
        report, named: scroll.name, conditions: report.conditions, gates: report.gates, scenarios: report.scenarios, in: options.output
    )
}
