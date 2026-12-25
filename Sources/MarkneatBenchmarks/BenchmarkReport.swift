import Foundation

/// The JSON `benchmark.sh scroll` writes: load costs, then per scenario its frame times, work per frame, settle times,
/// and layout artifacts, then the targets checked against them (`Gates`).
struct BenchmarkReport: Codable {
    var fixture: String
    var megabytes: Int
    /// The fixture's actual size, which the size-relative targets scale with.
    var fileMegabytes: Double
    var leaves: Int
    var items: Int
    /// Opening the fixture's file as the app does: reading and decoding it, parsing, then showing the first frame
    /// (`openMilliseconds`, the first-paint target, is all three).
    var readMilliseconds: Double
    var parseMilliseconds: Double
    var firstPaintMilliseconds: Double
    var openMilliseconds: Double
    /// For a file large enough to show its start first (`parseMilliseconds` is then only the start's): parsing the rest
    /// (or, for a start cut inside a block, the whole body), off the main actor in the app, then swapping the whole in,
    /// which is one long frame on it.
    var restParseMilliseconds: Double?
    var restShownMilliseconds: Double?
    /// Writing the document out after one keystroke's edit, re-checking what it wrote, as a save does. Only the rich
    /// fixture's, a document of many blocks: in the others the edit is to one huge block, which a save writes whole.
    var serializeAfterEditMilliseconds: Double?
    /// The process's footprint with the view up but no document yet, once the document first shows, once idle after
    /// the scenarios, and at its highest.
    var memoryBeforeLoadMB: Double
    var memoryAfterLoadMB: Double
    var memorySettledMB: Double
    var memoryPeakMB: Double
    /// What the process keeps allocated at the same points (`ScrollBenchmark.liveHeap()`), which the memory target
    /// counts: the footprint swings run to run with when the allocator hands freed memory back.
    var liveHeapBeforeLoadMB: Double
    var liveHeapAfterLoadMB: Double
    var liveHeapSettledMB: Double
    /// Whether the run saved its frames (`--frames`), whose bitmaps AppKit and ImageIO hold on to past the run: it isn't
    /// held to the memory target.
    var savedFrames = false
    var scenarios: [ScenarioReport]
    var artifacts: ArtifactCounts
    var conditions: RunConditions
    var gates: [GateResult] = []
}

struct ScenarioReport: Codable {
    var name: String
    var frames: Int
    var frameMilliseconds: Percentiles
    /// Frames over one 120 Hz refresh (8.3 ms) and over one 60 Hz refresh (16.7 ms).
    var hitchesOver8ms: Int
    var hitchesOver16ms: Int
    var mountsPerFrame: Summary
    var layoutsPerFrame: Summary
    /// For jumps, resizes, and theme changes: from the change until every off-main measurement had landed.
    var settleMilliseconds: Percentiles?
    /// Frames whose blocks' places were compared with the frame before: zero would mean the movement checks never ran.
    var comparedFrames: Int
    var artifacts: ArtifactCounts
    /// Each of `artifacts.anchorJumps`, when there are any.
    var jumps: [AnchorJump]?
}

struct Percentiles: Codable {
    var p50: Double
    var p95: Double
    var p99: Double
    var max: Double

    init(_ samples: [Double]) {
        let sorted = samples.sorted()
        func percentile(_ fraction: Double) -> Double {
            guard !sorted.isEmpty else {
                return 0
            }
            return sorted[min(Int((Double(sorted.count - 1) * fraction).rounded()), sorted.count - 1)]
        }
        p50 = Self.round(percentile(0.5))
        p95 = Self.round(percentile(0.95))
        p99 = Self.round(percentile(0.99))
        max = Self.round(sorted.last ?? 0)
    }

    static func round(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}

struct Summary: Codable {
    var mean: Double
    var max: Int

    init(_ samples: [Int]) {
        mean = samples.isEmpty ? 0 : Percentiles.round(Double(samples.reduce(0, +)) / Double(samples.count))
        max = samples.max() ?? 0
    }
}
