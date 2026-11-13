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
        guard let command = arguments.first, ["scroll", "source"].contains(command) else {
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
    // The fixture's string goes once parsed, so memory shows what a document opened from disk costs.
    let (document, parseMilliseconds) = {
        let markdown = switch options.fixture {
        case "code": Fixtures.codeFence(megabytes: options.megabytes)
        case "paragraph": Fixtures.longParagraph(megabytes: options.megabytes)
        case "table": Fixtures.table(rows: 10_000)
        default: Fixtures.rich(megabytes: options.megabytes)
        }
        let source = SourceBuffer(markdown)
        let start = DispatchTime.now()
        return (MarkdownParser.parse(source), ScrollBenchmark.milliseconds(since: start))
    }()
    let recorder = options.frames ? FrameRecorder(directory: options.output.appendingPathComponent("\(name)-frames", isDirectory: true)) : nil
    let benchmark = ScrollBenchmark(recorder: recorder)
    let firstPaint = benchmark.load(document)
    let memoryAfterLoad = ScrollBenchmark.memoryFootprint()
    let scenarios = benchmark.runAll(only: options.scenario)
    // Drawing a frame every 8 ms leaves buffers the run loop frees once idle; what stays after that is what the view holds.
    ScrollBenchmark.pump(until: DispatchTime.now().uptimeNanoseconds + 3_000_000_000)
    let report = BenchmarkReport(
        fixture: options.fixture,
        megabytes: options.megabytes,
        leaves: document.leaves.count,
        items: benchmark.list.layoutSnapshot().itemCount,
        parseMilliseconds: Percentiles.round(parseMilliseconds),
        firstPaintMilliseconds: Percentiles.round(firstPaint),
        memoryAfterLoadMB: memoryAfterLoad,
        memorySettledMB: ScrollBenchmark.memoryFootprint(),
        memoryPeakMB: ScrollBenchmark.memoryFootprint(peak: true),
        scenarios: scenarios,
        artifacts: scenarios.map(\.artifacts).reduce(ArtifactCounts(), +)
    )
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

NSApplication.shared.setActivationPolicy(.prohibited)
if options.command == "source" {
    write(SourceBenchmark.run(megabytes: options.megabytes), named: "source-\(options.megabytes)mb", to: options.output)
    exit(0)
}
let scroll = runScroll(options)
write(scroll.report, named: scroll.name, to: options.output)
exit(scroll.report.artifacts.total == 0 ? 0 : 1)
