import Foundation
import MarkneatKit

/// Keys at the edge of a segment that another of its block's segments meets: they go on into that one, as in one text
/// view, though each segment is a view of its own.
extension BlockListEngine {
    /// ←, →, Backspace, or Delete at the edge of `view`'s segment, at `location`, crossing into the segment beside it:
    /// the caret moves past the character there, or the key deletes it. Returns whether it did.
    func crossSegmentEdge(_ command: EditorCommand, in view: any BlockTextHosting, at location: Int) -> Bool {
        let forward: Bool
        switch command {
        case .moveLeft, .moveWordLeft, .deleteBackward:
            forward = false
        case .moveRight, .moveWordRight, .deleteForward:
            forward = true
        default:
            return false
        }
        guard let (leafIndex, range) = segmentEdge(of: view, forward: forward, at: location) else {
            return false
        }
        guard command.isDeletion else {
            history.breakTypingRun()
            placeCaret(at: DocumentPosition(index: leafIndex, offset: forward ? range.upperBound : range.lowerBound), upstream: !forward)
            return true
        }
        if commitStructural(touching: leafIndex, { $0.replaceText(in: range, ofLeaf: leafIndex, with: "") }) {
            // Where a paragraph's segments meet, Delete leaves the caret at the end of the one it was in.
            placeCaret(at: DocumentPosition(index: leafIndex, offset: range.lowerBound), upstream: forward)
        }
        return true
    }

    /// The character past the edge of `view`'s segment, at `location` (its start, or end when `forward`), where the
    /// block's next segment that way begins: a line break no segment shows, or a paragraph's character, as a range of
    /// its leaf's text. `nil` where `view` shows its block whole, `location` isn't at that edge, or the block ends there.
    func segmentEdge(of view: any BlockTextHosting, forward: Bool, at location: Int) -> (leaf: Int, range: Range<Int>)? {
        guard !segmented.isEmpty, let document, let item = item(of: view) else {
            return nil
        }
        let leafIndex = index.leaf(ofItem: item)
        guard let segments = segmented[document.leaves[leafIndex].id] else {
            return nil
        }
        let segment = item - index.firstItem(ofLeaf: leafIndex)
        guard forward ? location == (view.string as NSString).length && segment < segments.segmentCount - 1 : location == 0 && segment > 0 else {
            return nil
        }
        // The edge between `segment` and the one after it.
        let before = forward ? segment : segment - 1
        let start = segments.utf16Offset(ofSegment: before + 1)
        if segments.shownUTF16Count(ofSegment: before) < start - segments.utf16Offset(ofSegment: before) {
            return (leafIndex, (start - 1)..<start)
        }
        let text = segments.segment(forward ? before + 1 : before) as NSString
        guard text.length > 0 else {
            return nil
        }
        let character = text.rangeOfComposedCharacterSequence(at: forward ? 0 : text.length - 1)
        let base = segments.utf16Offset(ofSegment: forward ? before + 1 : before)
        return (leafIndex, (base + character.location)..<(base + NSMaxRange(character)))
    }
}
