import MarkneatKit

/// Parsing the very long paragraph the caret is in before its first key, which otherwise waits for all of it to be parsed.
extension BlockListEngine {
    /// Parses the block the caret is in off the main actor, where it shows in segments and isn't kept parsed
    /// (`MarkdownDocument.readAhead(ofLeaf:)`). A key typed before that's done parses it itself.
    func readAheadOfTyping() {
        guard isEditable, let document, let block = keyboardBlock, let item = item(of: block) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        guard leafIndex < document.leaves.count else {
            return
        }
        let id = document.leaves[leafIndex].id
        // One parse as the caret moves through the block's segments: cancelled, one still runs to its end.
        guard segmented[id] != nil, readAhead?.block != id, document.wantsReadAhead(ofLeaf: leafIndex) else {
            return
        }
        stopReadingAhead()
        readAhead = (id, Task { [weak self] in
            await document.readAhead(ofLeaf: leafIndex)
            if !Task.isCancelled {
                self?.readAhead = nil
            }
        })
    }

    /// A block can keep its identity as the document changes, so the old one's parse would pass for the new one's.
    func stopReadingAhead() {
        readAhead?.task.cancel()
        readAhead = nil
    }

    /// Ends every commit, once its edit shows. What was read ahead goes, as undo steps would keep it with the documents
    /// they hold.
    func editDidLand(from old: MarkdownDocument) {
        stopReadingAhead()
        let kept = document?.forgetReadAhead()
        readAheadOfTyping()
        controller?.editDidLand(in: self)
        host.didEdit()
        guard !segmented.isEmpty else {
            return
        }
        // Freed off the main actor, where a very long paragraph's content takes a third of a keystroke, and from its next
        // turn, as the key's own callers still hold `old`.
        Task {
            Task.detached { withExtendedLifetime((old, kept)) {} }
        }
    }
}
