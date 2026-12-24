import Foundation

extension Writer {
    /// Keeps `leaf`'s parsed text for `written` where it holds the bytes the text was read from, under the same prefixes;
    /// `copied`, written byte for byte, it does.
    mutating func keepParsedText(of leaf: Leaf, as written: Leaf, copied: Bool) {
        guard written.kind == leaf.kind, let text = document.parsedText(of: leaf), case .source(let range) = written.body,
              let read = Self.copiedLines(of: leaf), written.containers == read.prefixedFor,
              copied || ParsedContentCache.sameBytes(output[range], document.source.bytes[read.range]) else {
            return
        }
        parsedTexts[leaf.id] = ParsedText(range: range, kind: written.kind, containers: written.containers, text: text)
    }
}
