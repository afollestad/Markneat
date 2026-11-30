import Foundation

/// The text a leaf displays, as one string: what find searches and VoiceOver reads, and what word count counts, as
/// `wordText(of:)` gives it.
///
/// Its UTF-16 length is the leaf's `summary.displayLength`, so offsets into it add up across the document's B-tree.
/// Nonisolated and value-only, so find and accessibility can read a document snapshot off the main thread.
public enum PlainTextProjection {
    /// Separates a table row's cells.
    public static let cellSeparator = "\t"

    public static func text(of content: LeafContent) -> String {
        switch content {
        case .inline(let inline):
            inline.text
        case .text(let text):
            text
        case .cells(let cells):
            cells.map(\.text).joined(separator: cellSeparator)
        case .none:
            ""
        }
    }

    /// `text(of:)` with what shows as written (`.raw`: an HTML tag the editor doesn't render, an empty link's source)
    /// blanked to spaces, as long, for counting words in: a parse counts none in those (`InlineMeasure`), so an edited
    /// block, or a selection, counting a tag's name and attributes would make the count jump.
    static func wordText(of content: LeafContent) -> String {
        switch content {
        case .inline(let inline):
            blankingRaw(inline)
        case .cells(let cells):
            cells.map(blankingRaw).joined(separator: cellSeparator)
        case .text, .none:
            text(of: content)
        }
    }

    private static func blankingRaw(_ inline: InlineContent) -> String {
        blanking(inline.spans.compactMap { if case .raw = $0.style { $0.range } else { nil } }, in: inline.text)
    }

    /// `text` with the UTF-16 ranges `ranges` blanked to spaces, one for each unit.
    static func blanking(_ ranges: [Range<Int>], in text: String) -> String {
        guard !ranges.isEmpty else {
            return text
        }
        var units = Array(text.utf16)
        for range in ranges {
            let range = range.clamped(to: 0..<units.count)
            units.replaceSubrange(range, with: repeatElement(UInt16(UInt8(ascii: " ")), count: range.count))
        }
        return String(decoding: units, as: UTF16.self)
    }
}
