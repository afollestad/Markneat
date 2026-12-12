import Foundation

/// Blanks Markdown can't hold: spaces and tabs at a paragraph's, a heading's, or a cell's start or end, or beside a line
/// break, which the parser trims. An edit can leave them in the model, and what's written reads back without them.
extension Writer {
    /// Drops trailing spaces, except the one a task box needs (`- [ ] ` with nothing after is a task; `- [ ]` isn't).
    static func trimmingSpaces(_ line: [UInt8]) -> [UInt8] {
        var line = line
        while line.last == UInt8(ascii: " ") {
            line.removeLast()
        }
        if line.last == UInt8(ascii: "]"), line.count >= 3, line[line.count - 3] == UInt8(ascii: "[") {
            line.append(UInt8(ascii: " "))
        }
        return line
    }

    /// Gives `written`, `leaf` as written, the summary of `leaf`'s edited text, noting it for `remeasure(_:)` where that
    /// could read back shorter (`mayReadBackShorter(_:)`). Recorded before its bytes are all written, which the file's
    /// definitions come from.
    mutating func measureEdited(_ leaf: Leaf, writtenAs written: inout Leaf) {
        guard case .edited(let edited) = leaf.body else {
            return
        }
        written.summary = MarkdownDocument.summary(of: edited.content)
        if Self.mayReadBackShorter(edited.content) {
            remeasured.append(leaves.count)
        }
    }

    /// Whether `content` could read back with less text than it has: blanks where Markdown holds none. A cheap look at
    /// its ends and breaks, so only those leaves are read back (`remeasure(_:)`). A text block's lines are its bytes,
    /// which its re-based leaf reads back as written.
    private static func mayReadBackShorter(_ content: LeafContent) -> Bool {
        switch content {
        case .inline(let inline):
            hasBlankAtALineEnd(inline)
        case .cells(let cells):
            cells.contains(where: hasBlankAtALineEnd)
        case .text, .none:
            false
        }
    }

    /// Gives the leaves `remeasured` names the summaries of what they were written as, which the re-based `document`
    /// reads from the file: the model's text measured instead (`record`) would be longer, every offset after it in
    /// find's text and VoiceOver's (`DocumentText`) one along, and a view showing the leaf would take the blanks it
    /// shows for text the model holds (`BlockListEngine.shownDrift(ofLeaf:)`).
    func remeasure(_ document: inout MarkdownDocument) {
        for index in remeasured {
            var leaf = document.leaves[index]
            let summary = MarkdownDocument.summary(of: document.content(at: index))
            if summary != leaf.summary {
                leaf.summary = summary
                document.leaves[index] = leaf
            }
        }
    }

    /// Whether a space or tab starts or ends `inline`'s text or sits beside a line break, or a break starts or ends it.
    private static func hasBlankAtALineEnd(_ inline: InlineContent) -> Bool {
        let units = Array(inline.text.utf16)
        guard let first = units.first, let last = units.last else {
            return false
        }
        let isBlank = { (unit: UInt16) in unit == 0x20 || unit == 0x09 || unit == 0x2028 }
        if isBlank(first) || isBlank(last) {
            return true
        }
        for span in inline.spans where span.range.lowerBound > 0 && span.range.upperBound < units.count {
            switch span.style {
            case .softBreak, .hardBreak:
                if isBlank(units[span.range.lowerBound - 1]) || isBlank(units[span.range.upperBound]) {
                    return true
                }
            default:
                continue
            }
        }
        return false
    }
}
