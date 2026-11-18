import Foundation

/// Indented code a save wrote fenced (`MarkdownDocument.indentedCodeWrittenFenced`): a Return at its end that an
/// autosave caught before the next line was typed leaves a blank last line, which indented code can't hold.
extension MarkdownDocument {
    /// `leaf`, about to hold new content, made indented code again where a save only wrote it fenced: the next save
    /// writes it indented unless it still can't be (the line typed there, it can), so the code comes back as it was. A
    /// kind given it since (`setKind`) forgets it, so it's still the fence the save wrote.
    mutating func unfencingCode(_ leaf: inout Leaf) {
        if indentedCodeWrittenFenced.remove(leaf.id) != nil {
            leaf.kind = .code(.indented)
        }
    }
}
