import Foundation

/// Carrying a place through a leaf whose text changed only as definitions did (`ChangedLabels`).
extension MarkdownDocument {
    /// `position`, a place in `other` (its leaf's text then), at the same text of the leaf now, which reads otherwise
    /// for definitions that changed (`ChangedLabels`): each marker on one side matched with its `[^label]` text on the
    /// other (a place inside that text going after the marker), and the brackets a link's text gained or lost stepped
    /// over (a place among them going to where they stood). Where the two differ otherwise too, past the text both share
    /// at the leaf's start and end, by its distance from the end, and in what differs between them, at the same distance
    /// into it, up to its end. Unchanged where the two read alike. Both texts are read whole, once, however long: for a
    /// place a command carries, never a keystroke. Brackets are told from the link's by the characters alone, the first
    /// that match going together: beside brackets of its own text (`[[foo]]`), a place by them may land one off.
    public func position(of position: DocumentPosition, relinkedFrom other: [UInt16]) -> DocumentPosition {
        let index = position.index
        guard index >= 0, index < leaves.count else {
            return position
        }
        let text = Array(PlainTextProjection.text(of: content(at: index)).utf16)
        guard text != other else {
            return position
        }
        let offset = min(max(position.offset, 0), other.count)
        if let carried = Self.carry(offset, from: other, to: text) {
            return DocumentPosition(index: index, offset: carried)
        }
        let shortest = min(text.count, other.count)
        let prefix = zip(text, other).prefix { $0 == $1 }.count
        let suffix = zip(text.reversed(), other.reversed()).prefix(shortest - prefix).prefix { $0 == $1 }.count
        guard offset > prefix else {
            return DocumentPosition(index: index, offset: offset)
        }
        guard offset < other.count - suffix else {
            return DocumentPosition(index: index, offset: text.count - (other.count - offset))
        }
        return DocumentPosition(index: index, offset: min(offset, text.count - suffix))
    }

    /// `offset` in `old` carried to `new`, the two alike but for markers (U+FFFC) on one side that are their `[^label]`
    /// text on the other, and brackets around a link's text on one side only; `nil` where they differ otherwise.
    private static func carry(_ offset: Int, from old: [UInt16], to new: [UInt16]) -> Int? {
        var (was, now) = (0, 0)
        while was < old.count || now < new.count {
            if was == offset {
                return now
            }
            if was < old.count, now < new.count, old[was] == new[now] {
                (was, now) = (was + 1, now + 1)
            } else if was < old.count, old[was] == 0xFFFC, let length = InlineContent.footnoteTextEnd(in: new, at: now).map({ $0 - now }) {
                (was, now) = (was + 1, now + length)
            } else if now < new.count, new[now] == 0xFFFC, let length = InlineContent.footnoteTextEnd(in: old, at: was).map({ $0 - was }) {
                // A place inside the text goes after the marker it became.
                guard offset >= was + length else {
                    return now + 1
                }
                (was, now) = (was + length, now + 1)
            } else if let length = bracketsLength(in: new, at: now) {
                now += length
            } else if let length = bracketsLength(in: old, at: was) {
                guard offset >= was + length else {
                    return now
                }
                was += length
            } else {
                return nil
            }
        }
        return was == offset ? now : nil
    }

    /// How long the brackets at `start` of `units` that a link's text shows unresolved are: its opening `[`, or its `]`
    /// and the label after it (`[label]`, `[]`) where there's one; `nil` where there's neither.
    private static func bracketsLength(in units: [UInt16], at start: Int) -> Int? {
        guard start < units.count else {
            return nil
        }
        if units[start] == 0x5B {
            return 1
        }
        guard units[start] == 0x5D else {
            return nil
        }
        guard start + 1 < units.count, units[start + 1] == 0x5B else {
            return 1
        }
        var end = start + 2
        while end < units.count, units[end] != 0x5D, units[end] != 0x5B {
            end += 1
        }
        return end < units.count && units[end] == 0x5D ? end + 1 - start : 1
    }
}
