import Foundation

/// Finds YAML front matter: a `---` first line through the next `---` or `...` line.
enum FrontMatterScanner {
    /// The front matter's lines, or `nil` when the document doesn't start with closed front matter. YAML starts on the
    /// very next line (or the closing `---` does, for empty front matter), which tells front matter from a document
    /// that opens with a `---` divider and a blank line.
    static func scan(_ source: SourceBuffer) -> ClosedRange<Int>? {
        guard opens(source) else {
            return nil
        }
        // Compared as bytes, and only lines that start as a closer does: saving looks for one in every line of a file
        // opening on a divider (`Writer.finish`).
        let bytes = source.bytes
        for line in 1..<source.lineCount {
            let start = source.lineStarts[line]
            guard start < bytes.count, bytes[start] == UInt8(ascii: "-") || bytes[start] == UInt8(ascii: ".") else {
                continue
            }
            let content = lineContent(source, line)
            if content.elementsEqual("---".utf8) || content.elementsEqual("...".utf8) {
                return 0...line
            }
        }
        return nil
    }

    /// Whether `source` starts as front matter does, closed or not.
    static func opens(_ source: SourceBuffer) -> Bool {
        source.lineCount >= 2 && lineContent(source, 0).elementsEqual("---".utf8) && !lineContent(source, 1).isEmpty
    }

    /// A line's bytes without its line ending or trailing spaces.
    static func lineContent(_ source: SourceBuffer, _ line: Int) -> ArraySlice<UInt8> {
        var bytes = source.bytes[source.lineRange(line)]
        while let last = bytes.last, last == 10 || last == 13 || last == 32 || last == 9 {
            bytes.removeLast()
        }
        return bytes
    }
}
