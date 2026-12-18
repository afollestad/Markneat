import Foundation

/// Spaces a block's last line as its others (`RenderedBlock.spacesLastLine`); TextKit leaves it unspaced. On the line, not
/// as padding below it: TextKit takes a click below a text's last line for its end. Answering for one line answers for all.
nonisolated package final class SpacedLastLine: NSObject, NSLayoutManagerDelegate, Sendable {
    package static let shared = SpacedLastLine()

    package func layoutManager(
        _ layoutManager: NSLayoutManager,
        lineSpacingAfterGlyphAt glyphIndex: Int,
        withProposedLineFragmentRect rect: CGRect
    ) -> CGFloat {
        Self.lineSpacing(in: layoutManager, at: layoutManager.characterIndexForGlyph(at: glyphIndex))
    }

    /// The line spacing of the paragraph holding `character`, or the text's last.
    package static func lineSpacing(in layoutManager: NSLayoutManager, at character: Int) -> CGFloat {
        guard let storage = layoutManager.textStorage, storage.length > 0 else {
            return 0
        }
        let style = storage.attribute(.paragraphStyle, at: min(character, storage.length - 1), effectiveRange: nil) as? NSParagraphStyle
        return style?.lineSpacing ?? 0
    }

    package func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        BlockLineBreaks.shared.layoutManager(layoutManager, shouldBreakLineByWordBeforeCharacterAt: charIndex)
    }

    package func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldBreakLineByHyphenatingBeforeCharacterAt charIndex: Int
    ) -> Bool {
        BlockLineBreaks.shared.layoutManager(layoutManager, shouldBreakLineByHyphenatingBeforeCharacterAt: charIndex)
    }
}
