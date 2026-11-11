import Foundation

/// The JSON `benchmark.sh scroll` writes: load costs, then per scenario its frame times, work per frame, settle times,
/// and layout artifacts.
struct BenchmarkReport: Codable {
    var fixture: String
    var megabytes: Int
    var leaves: Int
    var items: Int
    var parseMilliseconds: Double
    var firstPaintMilliseconds: Double
    /// The process's footprint once the document first shows, once idle after the scenarios, and at its highest.
    var memoryAfterLoadMB: Double
    var memorySettledMB: Double
    var memoryPeakMB: Double
    var scenarios: [ScenarioReport]
    var artifacts: ArtifactCounts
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
