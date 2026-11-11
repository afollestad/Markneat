import Foundation

/// The text a leaf displays, as one string: what find searches, word count counts, and VoiceOver reads.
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
}
