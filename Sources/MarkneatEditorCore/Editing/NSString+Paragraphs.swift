import Foundation

extension NSString {
    /// Where a paragraph move from `location` lands: its paragraph's start or end, short of the break; and for a `step`,
    /// from that edge on past the break to the next paragraph's, as AppKit's ⇧⌥↑/↓ go.
    package func paragraphEdge(from location: Int, forward: Bool, step: Bool) -> Int {
        let edge = paragraphEdge(from: location, forward: forward)
        guard step, edge == location, forward ? location < length : location > 0 else {
            return edge
        }
        return paragraphEdge(from: location + (forward ? 1 : -1), forward: forward)
    }

    private func paragraphEdge(from location: Int, forward: Bool) -> Int {
        let paragraph = paragraphRange(for: NSRange(location: min(location, length), length: 0))
        guard forward else {
            return paragraph.location
        }
        let end = NSMaxRange(paragraph)
        let last = end > paragraph.location ? Unicode.Scalar(character(at: end - 1)) : nil
        return last.map(TypedText.lineBreaks.contains) == true ? end - 1 : end
    }
}
