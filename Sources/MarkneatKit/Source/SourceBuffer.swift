import Foundation

/// A document's text as UTF-8 bytes (byte order mark removed), with a line index.
///
/// Every leaf of a parsed document refers to byte ranges in one buffer, so a leaf the user never edited is written back
/// as exactly these bytes.
public struct SourceBuffer: Sendable, Equatable {
    public let bytes: [UInt8]
    /// The byte offset each line starts at; line `n` runs to `lineStarts[n + 1]` (or the end), newline included.
    public let lineStarts: [Int]
    /// The most common line ending, which edited text is written with.
    public let lineEnding: LineEnding

    public init(bytes: [UInt8]) {
        self.bytes = bytes
        var starts = [0]
        var counts = LineEndingCounts()
        // Over the buffer's memory, unchecked: a large file's open spends a pass over every byte here.
        bytes.withUnsafeBufferPointer { bytes in
            var index = 0
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\n"):
                    counts.lineFeed += 1
                    starts.append(index + 1)
                case UInt8(ascii: "\r"):
                    if index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "\n") {
                        counts.carriageReturnLineFeed += 1
                        index += 1
                    } else {
                        counts.carriageReturn += 1
                    }
                    starts.append(index + 1)
                default:
                    break
                }
                index += 1
            }
        }
        if starts.count > 1, starts.last == bytes.count {
            starts.removeLast()
        }
        lineStarts = bytes.isEmpty ? [] : starts
        lineEnding = counts.dominant
    }

    public init(_ text: String) {
        self.init(bytes: Array(text.utf8))
    }

    public var lineCount: Int { lineStarts.count }

    /// The bytes of line `line`, including its line ending.
    public func lineRange(_ line: Int) -> Range<Int> {
        let start = lineStarts[line]
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] : bytes.count
        return start..<end
    }

    /// The bytes of lines `lines`, including the last line's ending.
    public func range(ofLines lines: ClosedRange<Int>) -> Range<Int> {
        lineRange(lines.lowerBound).lowerBound..<lineRange(lines.upperBound).upperBound
    }

    /// The line containing byte `offset`; offsets past the end belong to the last line.
    public func line(containing offset: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= offset {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    public func text(_ range: Range<Int>) -> String {
        String(utf8: bytes[range])
    }
}

/// A line terminator.
public enum LineEnding: String, Sendable, Hashable {
    case lineFeed = "\n"
    case carriageReturnLineFeed = "\r\n"
    case carriageReturn = "\r"
}

private struct LineEndingCounts {
    var lineFeed = 0
    var carriageReturnLineFeed = 0
    var carriageReturn = 0

    /// Ties and files without line breaks default to `\n`.
    var dominant: LineEnding {
        if carriageReturnLineFeed > lineFeed, carriageReturnLineFeed >= carriageReturn {
            return .carriageReturnLineFeed
        }
        if carriageReturn > lineFeed, carriageReturn > carriageReturnLineFeed {
            return .carriageReturn
        }
        return .lineFeed
    }
}
