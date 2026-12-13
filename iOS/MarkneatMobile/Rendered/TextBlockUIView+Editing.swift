import MarkneatEditorCore
import MarkneatKit
import UIKit

/// Edits the canvas's text input makes in the block it's in, each made as a text view makes its own, through the rules
/// every platform's block shares (`TypingBlock.swift`), and the caret moves a text view would make inside the block.
extension TextBlockUIView {
    /// Puts `text` over `range`, as typing or a paste does, marking it as the input method's composition or ending the
    /// one there as `marking` says, before the edit settles: false when the rules refused it.
    @discardableResult
    func replace(_ range: NSRange, with text: String, marking: Bool? = nil) -> Bool {
        isEditing = true
        defer { isEditing = false }
        // A text view types over a selection, or deletes, with the first character's attributes it replaces.
        if range.length > 0, range.location < storage.length, !hasMarkedText() {
            typingAttributes = storage.attributes(at: range.location, effectiveRange: nil)
        }
        guard prepareEdit(of: range, with: text, allowed: { true }) else {
            return false
        }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        let length = (text as NSString).length
        if let marking {
            marked = marking ? NSRange(location: range.location, length: length) : nil
        }
        selectText(NSRange(location: range.location + length, length: 0))
        didChangeText()
        // Not for the app's commit of a composition, which lands it where it is, as the Mac's `unmarkText` does.
        if !isUnmarking, list?.keyboardView === self {
            scrollListToShow(textSelection)
        }
        return true
    }

    func didChangeText() {
        isEditing = true
        defer { isEditing = false }
        settleEdit {
            redrawWithoutLayout()
        }
    }

    /// Types `text` over the selection, or over the composition, which it commits.
    func insert(_ text: String) {
        let wasComposing = hasMarkedText()
        if replace(marked ?? textSelection, with: text, marking: false) {
            typed(text, wasComposing: wasComposing)
        }
    }

    /// The input method's marked text, `selected` within it; empty, it ends the composition, what it began over gone.
    func setMarked(_ text: String, selected: NSRange) {
        let range: NSRange
        if let marked {
            range = marked
        } else {
            _ = beginComposition(replacing: NSRange(location: NSNotFound, length: 0))
            range = textSelection
            // Composing from here: the edit that puts it in is the composition's own.
            marked = NSRange(location: range.location, length: 0)
        }
        guard replace(range, with: text, marking: true) else {
            if marked?.length == 0 {
                marked = nil
            }
            return
        }
        let length = (text as NSString).length
        if length == 0 {
            marked = nil
        } else {
            let start = min(selected.location, length)
            selectText(NSRange(location: range.location + start, length: min(selected.length, length - start)))
        }
        compositionMarked()
    }

    /// Lands the composition as it stands: the input method's own commit, or the app's (`byApp`) before it acts on the
    /// document.
    func unmark(byApp: Bool) {
        guard let marked else {
            return
        }
        isUnmarking = byApp
        insert((storage.string as NSString).substring(with: marked))
        isUnmarking = false
        if byApp {
            engine?.compositionDidChange(in: self)
        }
    }

    /// Takes the composition away uncommitted, as the block goes.
    func dropMarkedText() {
        marked = nil
    }

    func performKey(_ command: EditorCommand) {
        list?.canvas.perform(command)
    }

    func insertLineBreak() {
        insert("\u{2028}")
    }

    func typeText(_ text: String) {
        insert(text)
    }

    /// Deletes back from the caret by one character, or the selection.
    func deleteBackward() {
        let range = textSelection.length > 0 || textSelection.location == 0
            ? textSelection
            : storage.mutableString.rangeOfComposedCharacterSequence(at: textSelection.location - 1)
        if range.length > 0 {
            replace(range, with: "")
        }
    }

    func deleteForward() {
        let range = textSelection.length > 0 || textSelection.location >= storage.length
            ? textSelection
            : storage.mutableString.rangeOfComposedCharacterSequence(at: textSelection.location)
        if range.length > 0 {
            replace(range, with: "")
        }
    }

    func location(_ location: Int, movedBy move: SelectionMove) -> Int {
        let text = storage.mutableString
        let length = text.length
        switch move {
        case .character(let forward):
            if forward {
                return location < length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: location)) : length
            }
            return location > 0 ? text.rangeOfComposedCharacterSequence(at: location - 1).location : 0
        case .word(let forward):
            return wordEdge(from: location, forward: forward)
        case .lineEdge(let forward):
            guard let characters = line(at: location)?.characters else {
                return location
            }
            guard forward else {
                return characters.location
            }
            // Short of the line's break, or the space it wrapped at.
            let end = NSMaxRange(characters)
            let last = end > characters.location ? Unicode.Scalar(text.character(at: end - 1)) : nil
            return last.map { TypedText.lineBreaks.contains($0) || ($0 == " " && end < length) } == true ? end - 1 : end
        case .paragraph(let forward):
            let paragraph = text.paragraphRange(for: NSRange(location: min(location, length), length: 0))
            guard forward else {
                return paragraph.location
            }
            let end = NSMaxRange(paragraph)
            let last = end > paragraph.location ? Unicode.Scalar(text.character(at: end - 1)) : nil
            return last.map(TypedText.lineBreaks.contains) == true ? end - 1 : end
        case .document(let forward):
            return forward ? length : 0
        case .line, .page:
            return location
        }
    }

    /// Where a caret at `location` goes a line up or down within the block, at `column` in the view: `nil` past its edge.
    func location(_ location: Int, lineUp upward: Bool, atX column: CGFloat) -> Int? {
        guard let line = line(at: location)?.rect else {
            return nil
        }
        let lineY = upward ? line.minY - 1 : line.maxY + 1
        let used = layoutManager.usedRect(for: container)
        guard lineY >= used.minY, lineY < max(used.maxY, layoutManager.extraLineFragmentRect.maxY) else {
            return nil
        }
        return insertionIndex(at: CGPoint(x: column, y: lineY + textOrigin.y))
    }

    /// The laid-out line a caret at `location` sits on, in the container: the empty one after a closing line break
    /// at the end, which no character's glyph is on.
    private func line(at location: Int) -> (rect: CGRect, characters: NSRange)? {
        let length = storage.length
        guard length > 0 else {
            return nil
        }
        if location >= length, !layoutManager.extraLineFragmentRect.isEmpty {
            return (layoutManager.extraLineFragmentRect, NSRange(location: length, length: 0))
        }
        var glyphs = NSRange()
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, length - 1))
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphs)
        return (rect, layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
    }

    /// Each line's part of `range`'s text, in the view: the glyphs' own width, and the baseline under them.
    func lineParts(of range: NSRange) -> [(rect: CGRect, baseline: CGFloat)] {
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = textOrigin
        var parts: [(rect: CGRect, baseline: CGFloat)] = []
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { [layoutManager, container] line, _, _, lineGlyphs, _ in
            guard let shared = lineGlyphs.intersection(glyphs), shared.length > 0 else {
                return
            }
            let rect = layoutManager.boundingRect(forGlyphRange: shared, in: container)
            let baseline = line.minY + layoutManager.location(forGlyphAt: shared.location).y
            parts.append((rect.offsetBy(dx: origin.x, dy: origin.y), baseline + origin.y))
        }
        return parts
    }

    /// Each line's rect of `range`'s text, in the view.
    func lineRects(of range: NSRange) -> [CGRect] {
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = textOrigin
        var rects: [CGRect] = []
        layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: container) { rect, _ in
            rects.append(rect.offsetBy(dx: origin.x, dy: origin.y))
        }
        return rects
    }

    /// The start or end of the word at or beside `location`, as ⌥← and ⌥→ move.
    private func wordEdge(from location: Int, forward: Bool) -> Int {
        let text = storage.mutableString
        let isWord: (Int) -> Bool = { offset in
            Unicode.Scalar(text.character(at: offset)).map { CharacterSet.alphanumerics.contains($0) } ?? true
        }
        var offset = location
        if forward {
            while offset < text.length, !isWord(offset) {
                offset += 1
            }
            while offset < text.length, isWord(offset) {
                offset += 1
            }
        } else {
            while offset > 0, !isWord(offset - 1) {
                offset -= 1
            }
            while offset > 0, isWord(offset - 1) {
                offset -= 1
            }
        }
        return offset
    }
}
