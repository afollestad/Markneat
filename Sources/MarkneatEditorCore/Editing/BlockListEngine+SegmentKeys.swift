import Foundation
import MarkneatKit

/// Keys at the edge of a segment that another of its block's segments meets: they go on into that one, as in one text
/// view, though each segment is a view of its own.
extension BlockListEngine {
    /// A key at the edge of `view`'s segment, from `selection`, that goes on into the segment beside it, as it would in
    /// one text view. Returns whether it did.
    func crossSegmentEdge(_ command: EditorCommand, in view: any BlockTextHosting, selection: NSRange) -> Bool {
        // Over a selection, a character move or a delete stops at its edge; word and paragraph moves go on from there.
        guard selection.length == 0 || [.moveWordLeft, .moveWordRight, .moveToParagraphStart, .moveToParagraphEnd].contains(command) else {
            return false
        }
        let location = selection.location
        let forward: Bool
        switch command {
        case .moveWordLeft, .moveWordRight:
            let right = command == .moveWordRight
            guard let landed = wordAcrossSegments(from: right ? NSMaxRange(selection) : location, in: view, forward: right) else {
                return false
            }
            history.breakTypingRun()
            placeCaret(at: landed.position, upstream: landed.upstream)
            return true
        case .moveToParagraphStart, .moveToParagraphEnd:
            guard let edge = paragraphEdgeAcrossSegments(from: location, in: view, forward: command == .moveToParagraphEnd, step: false) else {
                return false
            }
            history.breakTypingRun()
            placeCaret(at: edge)
            return true
        case .moveLeft, .moveBackward, .deleteBackward:
            forward = false
        case .moveRight, .moveForward, .deleteForward:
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

    /// Where a word move from `location` in `view` lands when it would stop at its segment's edge short of a word's, which
    /// one text view would go on to in the next segment that way; and whether that's the end of the segment it's in.
    /// `nil` where the move stays in `view`.
    func wordAcrossSegments(from location: Int, in view: any BlockTextHosting, forward: Bool)
        -> (position: DocumentPosition, upstream: Bool)? {
        guard !segmented.isEmpty, let item = item(of: view), let next = segmentItem(beside: item, forward: forward) else {
            return nil
        }
        let text = view.string as NSString
        // Only with no word between `location` and the edge, where the view's own move stops. Read from the text: a move
        // tried in the view resets its selection, after which AppKit takes its start for the anchor.
        let between = forward ? NSRange(location: location, length: text.length - location) : NSRange(location: 0, length: location)
        guard text.rangeOfCharacter(from: .alphanumerics, options: [], range: between).location == NSNotFound else {
            return nil
        }
        guard let nextView = revealedView(ofItem: next) else {
            return nil
        }
        let nextLength = (nextView.string as NSString).length
        let landed = nextView.location(forward ? 0 : nextLength, movedBy: .word(forward: forward))
        let position = DocumentPosition(index: index.leaf(ofItem: next), offset: modelOffset(landed, in: nextView))
        return (position, forward && landed == nextLength)
    }

    /// Where a paragraph move from `location` in `view` lands past its segment: in a paragraph, whose segments are one
    /// paragraph, its block's edge; in code, whose lines are its paragraphs, the next line's edge for a `step` from the
    /// segment's edge. `nil` where the view's own move stands.
    func paragraphEdgeAcrossSegments(from location: Int, in view: any BlockTextHosting, forward: Bool, step: Bool) -> DocumentPosition? {
        guard !segmented.isEmpty, let document, let item = item(of: view), let next = segmentItem(beside: item, forward: forward) else {
            return nil
        }
        let leafIndex = index.leaf(ofItem: item)
        if Self.isInline(document.leaves[leafIndex].kind) {
            return DocumentPosition(index: leafIndex, offset: forward ? shownLength(ofLeaf: leafIndex) : 0)
        }
        guard step, location == (forward ? (view.string as NSString).length : 0), let nextView = revealedView(ofItem: next) else {
            return nil
        }
        let landed = nextView.location(forward ? 0 : (nextView.string as NSString).length, movedBy: .paragraphEdge(forward: forward))
        return DocumentPosition(index: leafIndex, offset: modelOffset(landed, in: nextView))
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
