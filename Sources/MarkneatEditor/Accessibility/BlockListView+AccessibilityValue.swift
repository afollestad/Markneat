import AppKit
import MarkneatKit

/// A new accessibility value an assistive app or an automation sets (`BlockListCanvas.setAccessibilityValue(_:)`), as
/// the one change it makes to the value now (`accessibilityText()`, the document's start): text changed inside one
/// block, typed over (`insertOverSelection`) where the value puts it, or whole blocks taken out. Plain text can't say
/// what more would change: lines put in between blocks take some block's kind, an item's box or number, or a quote; a
/// change in two places retypes everything between; an image or footnote marker can't come back as text. So the rest is
/// refused with a beep, the document as it was.
extension BlockListView {
    /// How far back a deletion is looked for in a form that takes whole blocks (`changeValue`), in UTF-16 units.
    private static let valueChangeReach = 4_096

    func setAccessibilityText(_ string: String) {
        guard isEditable, let text = accessibleText, text.length > 0 else {
            return
        }
        let old = Array(accessibilityText().utf16)
        // Every kind of line ending is a line feed, as the value has them (an AppleScript `return` is a carriage return).
        var new = Array(string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n").utf16)
        // The last block's break stands for the document's end, which stays: the text changes before it.
        let reachesEnd = old.count == text.length
        if reachesEnd, new.last != 0x0A {
            new.append(0x0A)
        }
        var prefix = 0
        while prefix < min(old.count, new.count) - (reachesEnd ? 1 : 0), old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < min(old.count, new.count) - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        guard prefix < old.count - suffix || prefix < new.count - suffix else {
            return
        }
        // Past where the limit cut the value, the text isn't there to match: a change reaching the cut has no place.
        guard reachesEnd || suffix > 0,
              changeValue(prefix..<(old.count - suffix), to: Array(new[prefix..<(new.count - suffix)]), old: old, text: text) else {
            NSSound.beep()
            return
        }
    }

    /// Makes the change of `range` of `old` (the value) to `replacement`: a deletion of whole blocks, looked for further
    /// back too, where the text before it repeats its end (deleting "Buy milk⏎" from "Buy milk⏎Buy eggs" first reads as
    /// "milk⏎Buy "); otherwise a change inside one block. Returns whether it's one this makes.
    private func changeValue(_ range: Range<Int>, to replacement: [UInt16], old: [UInt16], text: DocumentText) -> Bool {
        if replacement.isEmpty {
            var lower = range.lowerBound
            var upper = range.upperBound
            while true {
                if let leaves = wholeLeaves(lower..<upper, in: text) {
                    return deleteLeaves(leaves)
                }
                guard lower > 0, range.lowerBound - lower < Self.valueChangeReach, old[lower - 1] == old[upper - 1] else {
                    break
                }
                lower -= 1
                upper -= 1
            }
        }
        return replaceInBlock(range, with: replacement, old: old, text: text)
    }

    /// Types `replacement` over `range` of the text, widened to whole characters, inside one block that shows its text
    /// whole: splitting none (a line feed only in code's, raw HTML's, or front matter's text), in one cell of a table's
    /// row, overlapping no image or footnote marker, and, unless it only deletes, retyping no part of a style.
    private func replaceInBlock(_ range: Range<Int>, with replacement: [UInt16], old: [UInt16], text: DocumentText) -> Bool {
        guard let document = engine.document, let (leafIndex, start) = text.leaf(containing: range.lowerBound) else {
            return false
        }
        // Whole characters: a place inside one takes it whole, and the new text with it, as what's outside matches.
        var lower = range.lowerBound
        var upper = range.upperBound
        let first = accessibilityCharacterRange(at: lower)
        if first.location != NSNotFound, first.location < lower {
            lower = first.location
        }
        let last = accessibilityCharacterRange(at: upper)
        if last.location != NSNotFound, last.location < upper {
            upper = NSMaxRange(last)
        }
        guard upper <= start + engine.length(ofLeaf: leafIndex), upper <= old.count, engine.holdsCaret(leafIndex) else {
            return false
        }
        let typed = Array(old[lower..<range.lowerBound]) + replacement + Array(old[range.upperBound..<upper])
        let local = (lower - start)..<(upper - start)
        let content = document.content(at: leafIndex)
        if case .text = content {
        } else if typed.contains(0x0A) {
            return false
        }
        if case .cells = content, typed.contains(0x09) {
            return false
        }
        if let part = Self.inlineParts(of: content).last(where: { $0.start <= local.lowerBound }) {
            guard local.upperBound <= part.start + part.content.length, Self.retypes(local, of: part, keepingStyles: !typed.isEmpty) else {
                return false
            }
        }
        typeValueText(NSRange(location: lower, length: upper - lower), String(decoding: typed, as: UTF16.self))
        return true
    }

    /// Whether `local` of a leaf's text, in `part` (a paragraph's or cell's text, starting at `part.start`), can be
    /// typed over: it overlaps no image or footnote marker, and with `keepingStyles`, no style or line break starts or
    /// ends strictly inside it (retyped, a soft break would become a space). A deletion takes the parts of styles it
    /// covers as Delete does.
    private static func retypes(_ local: Range<Int>, of part: (start: Int, content: InlineContent), keepingStyles: Bool) -> Bool {
        let inside = (local.lowerBound + 1)..<max(local.upperBound, local.lowerBound + 1)
        for span in part.content.spans {
            let lower = part.start + span.range.lowerBound
            let upper = part.start + span.range.upperBound
            switch span.style {
            case .image, .footnoteReference:
                if lower < local.upperBound, upper > local.lowerBound {
                    return false
                }
            default:
                if keepingStyles, inside.contains(lower) || inside.contains(upper) {
                    return false
                }
            }
        }
        return true
    }

    /// Selects `range` of the text, taking the keyboard for the document first, and types `string` over it, as pasted
    /// text goes (no typed Markdown becomes a list or a style, which the value wouldn't say), keeping it where the value
    /// puts it (`keepingOffsets`). A refusal there beeps.
    private func typeValueText(_ range: NSRange, _ string: String) {
        // The keyboard elsewhere, or the canvas holding it with nothing selected, where nothing would go in.
        let inDocument = engine.documentHasKeyboard
        if !inDocument || (engine.caretPosition() == nil && engine.selection == nil && engine.blockSelection == nil) {
            takeKeyboardForAccessibility()
        }
        selectAccessibilityRange(range)
        guard NSEqualRanges(accessibilitySelectedRange(), range) else {
            NSSound.beep()
            return
        }
        engine.isPastingText = true
        defer { engine.isPastingText = false }
        insertOverSelection(string, keepingOffsets: true)
    }

    /// The leaves `range` of the text holds whole, with the breaks after them (from a leaf's start to another's) or
    /// before them (from a leaf's end to another's), or every leaf (from the first's start to the last's end, the
    /// document cleared): `nil` for any other range.
    private func wholeLeaves(_ range: Range<Int>, in text: DocumentText) -> Range<Int>? {
        guard let document = engine.document, let (first, firstStart) = text.leaf(containing: range.lowerBound),
              let (last, lastStart) = text.leaf(containing: range.upperBound), last > first else {
            return nil
        }
        let lastEnd = lastStart + engine.length(ofLeaf: last)
        if first == 0, range.lowerBound == 0, range.upperBound == lastEnd, last == document.leaves.count - 1 {
            return 0..<(last + 1)
        }
        if range.lowerBound == firstStart, range.upperBound == lastStart {
            return first..<last
        }
        if range.lowerBound == firstStart + engine.length(ofLeaf: first), range.upperBound == lastEnd {
            return (first + 1)..<(last + 1)
        }
        return nil
    }

    /// Deletes leaves `leaves` whole, as one step, as Delete does blocks selected whole (`deleteBlocks(named:)`), the
    /// caret where they were.
    private func deleteLeaves(_ leaves: Range<Int>) -> Bool {
        commitMarkedText()
        guard engine.commitStructural(touching: leaves.lowerBound, named: "Delete", { $0.deleteBlocks(leaves) }) else {
            return false
        }
        // An emptied document gets its one block first.
        engine.ensureABlock()
        guard let document = engine.document else {
            return true
        }
        let target = min(leaves.lowerBound, document.leaves.count - 1)
        engine.placeCaret(nearest: DocumentPosition(index: target, offset: leaves.lowerBound < document.leaves.count ? 0 : Int.max), backward: true)
        return true
    }
}
