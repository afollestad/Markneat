import Foundation

/// Blocks that write nothing Markdown reads (`MarkdownDocument.writesNothing(at:)`: empty paragraphs) at the document's
/// end aren't written. Blank lines read as nothing at a file's end, and leaving them out keeps the file as it was while
/// the editor shows an empty paragraph there for the caret (in an empty file, or after code it can't type at the end
/// of) until it's typed in.
extension MarkdownDocument {
    /// The index of the first of the leaves through the end that write nothing, or the leaf count when the last writes
    /// something. They have no bytes in the file, so they stand at its end (`sourceOffset(of:)`).
    var unwrittenStart: Int {
        var start = leaves.count
        while start > 0, writesNothing(at: start - 1) {
            start -= 1
        }
        return start
    }
}

extension Writer {
    /// The leaves from `unwrittenStart` on, as the re-based document keeps them: with no bytes to point into, each holds
    /// its content (empty) as edited, with its separator still to pick, for when it's typed in. Each sits in containers
    /// the last leaf written is in (`writesNothing(at:)`), which it takes as that leaf was written (an item renumbered,
    /// its text column moved), or typed in after the save, it would be written at the item's old column. An edited one
    /// keeps no lines of the file it was read from (`EditedBody.writtenIn`, `writtenAt`): the new file has none of it.
    func unwrittenLeaves() -> [Leaf] {
        let written = leaves.last?.containers
        return document.leaves.elements(in: unwrittenStart..<document.leaves.count).map { leaf in
            var leaf = leaf
            let depth = leaf.containers.depth
            if let written, depth > 0, ContainerPrefixes.sharedDepth(written, leaf.containers) == depth {
                leaf.containers = depth == written.depth ? written : ContainerPath(Array(written.frames.prefix(depth)))
            }
            leaf.trivia = .automatic
            if case .edited(let body) = leaf.body {
                leaf.body = .edited(EditedBody(content: body.content, prefixes: body.prefixes, hiddenCells: body.hiddenCells))
                return leaf
            }
            leaf.body = .edited(EditedBody(content: .inline(.empty)))
            return leaf
        }
    }
}
