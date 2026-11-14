import AppKit
import Foundation
@_spi(Benchmarks) import MarkneatEditor
import MarkneatKit

/// `MarkneatBenchmarks <scroll|source> [--size MB] [--fixture rich|code|paragraph|table] [--scenario NAME] [--frames] [--output DIR]`,
/// run by `scripts/benchmark.sh`. Prints a JSON report and writes it to DIR, with frames when asked for. Exits 1 when the
/// scroll benchmark finds a layout artifact.
struct Options {
    static let usage = "usage: MarkneatBenchmarks <scroll|source> [--size MB] [--fixture rich|code|paragraph|table] [--scenario NAME] [--frames] "
        + "[--output DIR]"

    var command: String
    var megabytes = 10
    var fixture = "rich"
    var frames = false
    /// Only this scroll scenario, when set.
    var scenario: String?
    var output = URL(fileURLWithPath: ".build/benchmarks", isDirectory: true)

    init(_ arguments: [String]) throws {
        // `fixture` is the scroll benchmark's own: it writes the fixture's file from a process of its own (`Fixtures.file`).
        guard let command = arguments.first, ["scroll", "source", "fixture"].contains(command) else {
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
                guard ScrollBenchmark.scenarioNames.contains(value) else {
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
        scenarios: scenarios,
        artifacts: scenarios.map(\.artifacts).reduce(ArtifactCounts(), +)
    )
    report.gates = Gates.scroll(report)
    return (name, report)
}

func write<Report: Encodable>(_ report: Report, named name: String, to directory: URL) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let json = (try? encoder.encode(report)) ?? Data()
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? json.write(to: directory.appendingPathComponent("\(name).json"))
    FileHandle.standardOutput.write(json)
    FileHandle.standardOutput.write(Data("\n".utf8))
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
if options.command == "source" {
    let report = SourceBenchmark.run(megabytes: options.megabytes)
    write(report, named: "source-\(options.megabytes)mb", to: options.output)
    Gates.print(report.gates)
    exit(0)
}
let scroll = runScroll(options)
write(scroll.report, named: scroll.name, to: options.output)
Gates.print(scroll.report.gates)
exit(scroll.report.artifacts.total == 0 ? 0 : 1)
