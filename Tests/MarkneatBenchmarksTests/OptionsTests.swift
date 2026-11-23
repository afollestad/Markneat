import Foundation
import Testing

@testable import MarkneatBenchmarks

/// `MarkneatBenchmarks`' arguments: what each benchmark takes, and what it refuses rather than ignore.
@Suite
struct OptionsTests {
    /// The scroll benchmark's fixture is written by a child process of its own, which every fixture's arguments reach.
    @Test(arguments: ["rich", "code", "paragraph", "table"])
    func theFixtureWriterTakesEachFixture(fixture: String) throws {
        let options = try Options(["fixture", "--fixture", fixture, "--size", "10", "--output", "/dev/null"])
        #expect(options.fixture == fixture)
    }

    @Test
    func eachBenchmarkTakesItsOwnScenarios() throws {
        #expect(try Options(["scroll", "--fixture", "table", "--scenario", "fling", "--frames"]).scenario == "fling")
        #expect(try Options(["edit", "--size", "20", "--scenario", "replaceAll"]).scenario == "replaceAll")
        #expect(throws: UsageError.self) {
            try Options(["edit", "--scenario", "fling"])
        }
    }

    /// An option a benchmark would ignore is refused.
    @Test(arguments: [
        ["edit", "--fixture", "code"], ["edit", "--frames"], ["source", "--fixture", "table"], ["source", "--frames"],
        ["source", "--scenario", "typing"]
    ])
    func optionsABenchmarkWouldIgnoreAreRefused(arguments: [String]) {
        #expect(throws: UsageError.self) {
            try Options(arguments)
        }
    }
}
