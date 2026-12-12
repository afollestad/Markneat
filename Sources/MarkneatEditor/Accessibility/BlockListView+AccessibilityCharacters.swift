import AppKit
import MarkneatKit

/// The text's characters and style ranges as VoiceOver reads them, and places an assistive app sets, in the text's
/// offsets (`BlockListView+Accessibility.swift`).
extension BlockListView {
    /// The composed character at `offset`, as a range of the text.
    func accessibilityCharacterRange(at offset: Int) -> NSRange {
        guard let text = accessibleText, let (leafIndex, start) = text.leaf(containing: offset) else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let units = text.units(ofLeaf: leafIndex)
        let local = offset - start
        guard local < units.count else {
            return NSRange(location: offset, length: 1)
        }
        let character = Self.composedCharacter(at: local, in: units)
        return NSRange(location: start + character.lowerBound, length: character.count)
    }

    /// `range` of the text moved to whole composed characters, as a block's caret and selections always are: an assistive
    /// app can ask for a place inside one, where text put in would split it, saving an emoji's two halves as two U+FFFDs,
    /// or putting a letter's accent on what's typed. A range takes the characters its ends are in whole, but an end moved
    /// from `current`, the selection now, while the other stays (and a caret moved forward from a caret) goes to the edge
    /// it was moving toward, so an app stepping a unit at a time gets past the character rather than back where it was.
    func accessibilityRangeOfCharacters(in range: NSRange, from current: NSRange) -> NSRange {
        func snapped(_ place: Int, forward: Bool) -> Int {
            let character = accessibilityCharacterRange(at: place)
            guard character.location != NSNotFound, character.location < place else {
                return place
            }
            return forward ? NSMaxRange(character) : character.location
        }
        let start = range.location
        let end = NSMaxRange(range)
        guard range.length > 0 else {
            return NSRange(location: snapped(start, forward: current.length == 0 && start > current.location), length: 0)
        }
        let lower = snapped(start, forward: end == NSMaxRange(current) && start > current.location)
        // Never before the start: past `composedCharacter`'s look-back, a run of flags can pair differently at each end.
        let upper = max(snapped(end, forward: !(start == current.location && end < NSMaxRange(current))), lower)
        return NSRange(location: lower, length: upper - lower)
    }

    /// The composed character holding `local`, as a range of `units` (a block's text), found in a window around it, since
    /// reading a long block's whole text for each character would be slow. The window starts where a character must (an
    /// ASCII character other than a line feed, which can be a carriage return's) up to 1,024 units back, since a run of
    /// flags pairs its halves from where it starts; it never ends inside a unit pair, whose first half would read as
    /// U+FFFD, ending the character there; and it widens until the character doesn't reach an edge the text goes on past:
    /// an emoji sequence or a letter's stack of accents can run to dozens of units.
    static func composedCharacter(at local: Int, in units: [UInt16]) -> Range<Int> {
        let startsCharacter = { (offset: Int) in
            offset == 0 || offset == units.count || (units[offset] < 0x80 && units[offset] != 0x0A)
        }
        var reach = 16
        while true {
            var lower = max(local - reach, 0)
            let farthest = max(lower - 1_024, 0)
            while lower > farthest, !startsCharacter(lower) {
                lower -= 1
            }
            var upper = min(local + reach, units.count)
            if upper < units.count, UTF16.isTrailSurrogate(units[upper]) {
                upper += 1
            }
            let found = (String(decoding: units[lower..<upper], as: UTF16.self) as NSString)
                .rangeOfComposedCharacterSequence(at: local - lower)
            let start = lower + found.location
            let end = start + found.length
            if (start > lower || startsCharacter(lower)) && (end < upper || startsCharacter(upper)) {
                return start..<end
            }
            reach *= 2
        }
    }

    /// A block's text and the break after it: the text VoiceOver reads attributes for together. A long block's comes in
    /// pieces of `accessibilityStyleRangeLimit` (whose attributes are its text's alone, `describe`), since VoiceOver
    /// fetches the whole range: a 100 MB code block's would take it a few hundred milliseconds.
    func accessibilityStyleRange(at offset: Int) -> NSRange {
        guard let text = accessibleText, let (leafIndex, start) = text.leaf(containing: offset) else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let length = engine.length(ofLeaf: leafIndex)
        guard length >= LeafTextCache.threshold else {
            return NSRange(location: start, length: length + 1)
        }
        let units = text.units(ofLeaf: leafIndex)
        // A piece's edges move past the second half of a character in two units, so no piece starts or ends in one.
        func edge(_ piece: Int) -> Int {
            guard piece > 0 else {
                return 0
            }
            let offset = min(piece * Self.accessibilityStyleRangeLimit, length + 1)
            return offset < units.count && UTF16.isTrailSurrogate(units[offset]) ? offset + 1 : offset
        }
        let local = offset - start
        var piece = local / Self.accessibilityStyleRangeLimit
        if local < edge(piece) {
            piece -= 1
        }
        let lower = edge(piece)
        return NSRange(location: start + lower, length: edge(piece + 1) - lower)
    }
}
