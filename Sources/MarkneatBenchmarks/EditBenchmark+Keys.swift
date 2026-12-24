import Foundation
@_spi(Benchmarks) import MarkneatEditor
import MarkneatKit

/// The keys the typing scenarios press.
extension EditBenchmark {
    /// Keys enough that the p99 leaves out the three slowest: the system can hold up two in a row, and some blocks are
    /// read whole for the first.
    static let keyCount = 300

    /// Two letters then Return, over and over: at the end of a list's item, each Return makes an item that the next
    /// letters go into, so none ends the list.
    static let listKeys = (0..<keyCount).map { $0 % 3 == 2 ? "\n" : $0 % 3 == 0 ? "x" : "y" }

    /// Some `keyCount` keys: `keys`, then Backspace over the `growth` characters they leave, by turns, ending typed.
    /// Typed on and on instead, they would time a block outgrowing its lines, or a word as long as no one types.
    static func retyping(_ keys: [String], growth: Int) -> [String] {
        var pressed = keys
        while pressed.count < keyCount {
            pressed += Array(repeating: "\u{8}", count: growth) + keys
        }
        return pressed
    }

    /// Types `key`, the first in the block the caret is in, once that's been parsed ahead of it: the scenario
    /// `<name>FirstKey`.
    static func typeFirstKey(_ key: String, in benchmark: ScrollBenchmark, for name: String, into report: inout Report) {
        waitForReadAhead(in: benchmark, for: name)
        let first = benchmark.scenario(name + "FirstKey") {
            benchmark.frame(.jumped) {}
            benchmark.startTiming()
            press([key], in: benchmark, for: name)
        }
        report.scenarios.append(first)
        report.artifacts += first.artifacts
    }

    private static func waitForReadAhead(in benchmark: ScrollBenchmark, for name: String) {
        let deadline = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
        while benchmark.list.isReadingAhead {
            guard DispatchTime.now().uptimeNanoseconds < deadline else {
                fatalError("\(name): the block wasn't parsed ahead of its first key")
            }
            ScrollBenchmark.pump(until: DispatchTime.now().uptimeNanoseconds + 1_000_000)
        }
    }

    /// Presses each of `keys` in a frame of its own, checking after it, untimed, that the text changed: a key the view
    /// with the keyboard didn't take would time nothing, and `retyping` ends on the text its first keys made, so the rest
    /// could all miss unseen.
    static func press(_ keys: [String], in benchmark: ScrollBenchmark, for name: String) {
        var length = benchmark.list.shownDocument.map { DocumentText($0).length }
        for key in keys {
            benchmark.frame(.edited) {
                switch key {
                case "\n":
                    benchmark.list.pressReturn()
                case "\u{8}":
                    benchmark.list.pressBackspace()
                default:
                    benchmark.list.typeAtCaret(key)
                }
            }
            let pressed = benchmark.list.shownDocument.map { DocumentText($0).length }
            guard pressed != length else {
                fatalError("\(name): a key didn't land")
            }
            length = pressed
        }
    }
}
