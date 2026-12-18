import MarkneatKit

/// Where a block's lines may break. It holds no state, so one serves every layout manager laying out a block's text, on
/// whichever thread each lays out.
nonisolated package final class BlockLineBreaks: NSObject, NSLayoutManagerDelegate, Sendable {
    package static let shared = BlockLineBreaks()

    /// Never between a footnote's marker and the text it follows: a marker is an attachment, which TextKit takes for a
    /// word of its own, so a line could end after `text.` and the next start with the marker. Where the lines are
    /// balanced, only where they're planned to break (`BlockTextLayoutManager.lineBreaks`).
    package func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        if let storage = layoutManager.textStorage, charIndex < storage.length,
           let attachment = storage.attribute(.attachment, at: charIndex, effectiveRange: nil) as? NSTextAttachment,
           AttachmentCell.of(attachment) is FootnoteCell {
            return false
        }
        return (layoutManager as? BlockTextLayoutManager)?.lineBreaks?.allowsBreak(before: charIndex) ?? true
    }

    /// Never at a soft hyphen where the lines are balanced: `LineBreakPlanner` takes the word it splits for one.
    package func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldBreakLineByHyphenatingBeforeCharacterAt charIndex: Int
    ) -> Bool {
        guard let plan = (layoutManager as? BlockTextLayoutManager)?.lineBreaks else {
            return true
        }
        return charIndex < plan.balancedFrom
    }
}
