import Foundation

/// Splits a large document into chunks that parse to exactly the same blocks separately as together, so they can be
/// parsed in parallel.
///
/// A split goes only before a line that starts at column 0 right after a blank line, outside fenced code and raw HTML
/// blocks, and that isn't a list marker or `>`. After a blank line such a line closes every open list, quote, and
/// paragraph, so nothing on either side depends on the other. (A list marker there would continue the list above.) It
/// ends a footnote too, which only an indented or empty line carries on (`BlockWalker+Footnotes.swift`).
/// Link reference definitions don't affect block structure, and inlines are parsed later against the whole document's
/// definitions.
enum SafeSplitScanner {
    /// Chunks smaller than this aren't worth a thread.
    static let defaultMinimumChunkBytes = 256 * 1_024
    /// Documents smaller than this parse in one piece.
    static let parallelThresholdBytes = 1_024 * 1_024

    /// Line ranges covering `lines`, each at least `minimumChunkBytes` long except possibly the last; or, once `stop` is
    /// set, the rest as the last, unscanned, which the parse then drops.
    static func chunks(_ source: SourceBuffer, lines: Range<Int>, minimumChunkBytes: Int, stop: ParseStop? = nil) -> [Range<Int>] {
        var chunks: [Range<Int>] = []
        var start = lines.lowerBound
        // A split leaves no fence or HTML block open, so each chunk is scanned afresh from where the last one ended.
        while stop?.isSet != true, let chunk = firstChunk(source, lines: start..<lines.upperBound, minimumChunkBytes: minimumChunkBytes) {
            chunks.append(chunk)
            start = chunk.upperBound
        }
        if start < lines.upperBound {
            chunks.append(start..<lines.upperBound)
        }
        return chunks
    }

    /// The first of `chunks(_:lines:minimumChunkBytes:)`'s chunks that ends at a split, found without scanning past it:
    /// `nil` when nothing in `lines` can be split off, so the lines are one chunk, or when the chunk would run past
    /// `maximumBytes`.
    static func firstChunk(_ source: SourceBuffer, lines: Range<Int>, minimumChunkBytes: Int, maximumBytes: Int = .max) -> Range<Int>? {
        let chunkStart = lines.lowerBound
        var state = BlockState()
        var previousBlank = true
        for line in lines {
            let bytes = source.bytes[source.lineRange(line)]
            let chunkBytes = source.lineStarts[line] - source.lineStarts[chunkStart]
            // Before a split, which would take in the line before this one, however long.
            guard chunkBytes <= maximumBytes else {
                return nil
            }
            if line > chunkStart, chunkBytes >= minimumChunkBytes, previousBlank, !state.isInsideRawBlock, isSafeStart(bytes) {
                return chunkStart..<line
            }
            state.advance(over: bytes)
            previousBlank = LineClassifier.isBlank(bytes)
        }
        return nil
    }

    private static func isSafeStart(_ line: ArraySlice<UInt8>) -> Bool {
        guard let first = line.first, !LineClassifier.isSpaceOrNewline(first), first != UInt8(ascii: ">") else {
            return false
        }
        return LineClassifier.listMarkerEnd(line) == nil
    }
}

/// Tracks whether a line falls inside fenced code or an HTML block that can contain blank lines.
private struct BlockState {
    private var fence: (character: UInt8, length: Int)?
    private var htmlEnd: [UInt8]?

    var isInsideRawBlock: Bool { fence != nil || htmlEnd != nil }

    mutating func advance(over line: ArraySlice<UInt8>) {
        let content = LineClassifier.strippingQuotePrefix(line)
        if let open = fence {
            if let run = fenceRun(content), run.character == open.character, run.length >= open.length,
               content.dropFirst(run.length).allSatisfy(LineClassifier.isSpaceOrNewline) {
                fence = nil
            }
            return
        }
        if let end = htmlEnd {
            if contains(line, end) {
                htmlEnd = nil
            }
            return
        }
        if let run = fenceRun(content), run.length >= 3 {
            fence = run
        } else if let end = LineClassifier.htmlBlockEndMarker(content), !contains(content.dropFirst(), end) {
            htmlEnd = end
        }
    }

    private func fenceRun(_ line: ArraySlice<UInt8>) -> (character: UInt8, length: Int)? {
        guard let first = line.first, first == UInt8(ascii: "`") || first == UInt8(ascii: "~") else {
            return nil
        }
        let length = line.prefix { $0 == first }.count
        return length >= 3 ? (first, length) : nil
    }

    private func contains(_ line: ArraySlice<UInt8>, _ needle: [UInt8]) -> Bool {
        let lowered = Array(String(utf8: line).lowercased().utf8)
        guard lowered.count >= needle.count else {
            return false
        }
        return (0...(lowered.count - needle.count)).contains { lowered[$0..<$0 + needle.count].elementsEqual(needle) }
    }
}
