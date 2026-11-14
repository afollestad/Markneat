import Foundation

/// Every line's state at once, for a highlighter taking up a large file's text whole.
extension MarkdownLineLexer {
    /// Where a line starts in a new state: every line from `start` (a UTF-16 offset) on starts in `state`, until the next
    /// change.
    public struct StateChange: Hashable, Sendable {
        public let start: Int
        public let state: State

        public init(start: Int, state: State) {
            self.start = start
            self.state = state
        }
    }

    /// Where lines start in a new state, from the top of `text` down, at UTF-16 offsets: what a highlighter caches, found
    /// in one pass over the UTF-8 that lexes only the lines that can change the state (`fenceRun(changing:)`). Lines end
    /// where `NSString.lineRange(for:)` ends them.
    public static func stateChanges(in text: String) -> [StateChange] {
        var text = text
        text.makeContiguousUTF8()
        return text.utf8.withContiguousStorageIfAvailable { bytes in
            var scanner = StateChangeScanner(bytes: bytes)
            return scanner.scan()
        } ?? [StateChange(start: 0, state: .normal)]
    }
}

/// One pass of `MarkdownLineLexer.stateChanges(in:)` over a text's UTF-8.
private struct StateChangeScanner {
    let bytes: UnsafeBufferPointer<UInt8>
    private(set) var changes = [MarkdownLineLexer.StateChange(start: 0, state: .normal)]
    private var state = MarkdownLineLexer.State.normal
    /// The fence characters whose runs can change the current state, and how long a run must be; `nil` reads every
    /// line.
    private var run = MarkdownLineLexer.fenceRun(changing: .normal)
    private var lineStart = 0
    private var lineStartUTF16 = 0
    private var utf16 = 0
    private var runCharacter: UInt8 = 0
    private var runLength = 0
    private var holdsRun = false

    init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    mutating func scan() -> [MarkdownLineLexer.StateChange] {
        let count = bytes.count
        var index = 0
        while index < count {
            let byte = bytes[index]
            switch byte {
            case 0x0A:
                endLine(at: index, terminator: 1, terminatorUTF16: 1)
                index += 1
            case 0x0D:
                let crlf = index + 1 < count && bytes[index + 1] == 0x0A
                endLine(at: index, terminator: crlf ? 2 : 1, terminatorUTF16: crlf ? 2 : 1)
                index += crlf ? 2 : 1
            case 0xC2 where index + 1 < count && bytes[index + 1] == 0x85,
                 0xE2 where index + 2 < count && bytes[index + 1] == 0x80 && (bytes[index + 2] == 0xA8 || bytes[index + 2] == 0xA9):
                // U+0085, U+2028, and U+2029 end lines too, though a highlighter reads them as part of the line they end.
                let length = byte == 0xC2 ? 2 : 3
                utf16 += 1
                endLine(at: index + length, terminator: 0, terminatorUTF16: 0, isEnded: true)
                index += length
            default:
                note(byte)
                index += 1
            }
        }
        endLine(at: count, terminator: 0, terminatorUTF16: 0, isEnded: false)
        return changes
    }

    /// Counts a byte inside a line: toward a fence run, and toward the line's UTF-16 length (a continuation byte adds
    /// nothing, a four-byte sequence's lead two).
    private mutating func note(_ byte: UInt8) {
        if let run, byte < 0x80, run.characters.contains(UInt16(byte)) {
            runLength = byte == runCharacter ? runLength + 1 : 1
            runCharacter = byte
            if runLength >= run.length {
                holdsRun = true
            }
        } else {
            runLength = 0
        }
        utf16 += byte & 0xC0 == 0x80 ? 0 : (byte >= 0xF0 ? 2 : 1)
    }

    /// Reads the line up to `end`, if it can change the state, and starts the next `terminator` bytes on. A line ended by
    /// a line ending (`isEnded`) has a line after it, if only the empty one at the very end of the text.
    private mutating func endLine(at end: Int, terminator: Int, terminatorUTF16: Int, isEnded: Bool = true) {
        if lineStartUTF16 == 0 || run == nil || holdsRun {
            let line = Array(String(utf8: UnsafeBufferPointer(rebasing: bytes[lineStart..<end])).utf16)
            let next = MarkdownLineLexer.state(after: line, startingIn: state, isFirstLine: lineStartUTF16 == 0)
            if next != state {
                // A last line with no line ending has no line after it to start.
                if isEnded {
                    changes.append(MarkdownLineLexer.StateChange(start: utf16 + terminatorUTF16, state: next))
                }
                state = next
                run = MarkdownLineLexer.fenceRun(changing: state)
            }
        }
        utf16 += terminatorUTF16
        lineStart = end + terminator
        lineStartUTF16 = utf16
        runLength = 0
        holdsRun = false
    }
}
