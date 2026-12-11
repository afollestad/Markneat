import AppKit
import MarkneatKit

/// Input methods' compositions across the blocks: committed before anything acts on the document, and reported to the
/// app, which holds reloads and saves for them (`TextBlockView+Compositions.swift`).
extension BlockListView {
    /// Commits an input method's composition in the block that has one, as before undo, a theme change, or a mode
    /// switch: marked text never reaches the model, so it would be lost. A reload drops it instead (`setDocument`).
    public func commitMarkedText() {
        for block in engine.mounted.values where block.view.textBlock.hasMarkedText() {
            block.view.textBlock.unmarkText()
            // The input method lets go of the composition too, or it would send it again with the next key.
            block.view.textBlock.inputContext?.discardMarkedText()
        }
        // And what one emptied left, not yet read back.
        for block in engine.mounted.values where block.view.textBlock.awaitsReadBack {
            block.view.textBlock.readBackEmptiedComposition()
        }
    }

    /// Commits compositions (`commitMarkedText()`) and returns `position`, a place found in its block's text as the view
    /// showed it, where it is now, and `carry`, which does the same for any other place found there, or nil where the
    /// commit didn't change that text (or took its view away): a composition the commit lands as a key typed (one character closing Markdown,
    /// such as a dead key's `` ` `` still waiting as a click comes) takes the Markdown's characters out, before it and
    /// around the text they style, and one landing in an empty block takes its placeholder out after it.
    func commitMarkedText(carrying position: DocumentPosition) -> (position: DocumentPosition, carry: ((Int) -> Int)?) {
        let leafIndex = position.index
        guard let view = engine.mounted.values.first(where: { $0.leaf == leafIndex && $0.view.textBlock.hasMarkedText() })?.view.textBlock else {
            commitMarkedText()
            return (position, nil)
        }
        // A copy: the view's own string is its storage's, which the commit changes.
        let before = NSString(string: view.string)
        commitMarkedText()
        let after = NSString(string: view.string)
        guard engine.mounted.values.contains(where: { $0.leaf == leafIndex && $0.view.textBlock === view }),
              !after.isEqual(to: before as String) else {
            return (position, nil)
        }
        let carry = { Self.carry($0, from: before, to: after) }
        var carried = position
        carried.offset = carry(position.offset)
        return (carried, carry)
    }

    /// `location` in `before`, a block's text as it showed a composition, as a location in `after`, the text once it
    /// landed. The commit changed one stretch of it, found between the text the two share at their start and at their
    /// end: a place outside that stretch keeps its text; inside it, the Markdown a key closes came out around the text
    /// it styles, where a place keeps its place, one in the characters taken out going to the nearest place left.
    static func carry(_ location: Int, from before: NSString, to after: NSString) -> Int {
        let shorter = min(before.length, after.length)
        var common = 0
        while common < shorter, before.character(at: common) == after.character(at: common) {
            common += 1
        }
        var kept = 0
        while kept < shorter - common, before.character(at: before.length - 1 - kept) == after.character(at: after.length - 1 - kept) {
            kept += 1
        }
        guard location < before.length - kept else {
            return min(max(location + after.length - before.length, 0), after.length)
        }
        guard location > common else {
            return location
        }
        let styled = after.substring(with: NSRange(location: common, length: after.length - kept - common))
        let found = styled.isEmpty
            ? NSNotFound
            : before.range(of: styled, options: .literal, range: NSRange(location: common, length: before.length - kept - common)).location
        let opening = found == NSNotFound ? 0 : found - common
        return common + min(max(location - common - opening, 0), (styled as NSString).length)
    }

    /// Whether an input method is composing in any block, or one just emptied left a change not yet read back
    /// (`TextBlockView.awaitsReadBack`): either way the view holds text the document doesn't.
    var isComposing: Bool {
        engine.mounted.values.contains { $0.view.textBlock.hasMarkedText() || $0.view.textBlock.awaitsReadBack }
    }

    /// Tells the app whether an input method is composing in any block, which keeps a reload from taking the
    /// composition (one block's ending, or typing elsewhere, says nothing of another's), and fits `view`'s block to its
    /// text: a composition isn't committed, so `apply` doesn't measure it, as it grows or as it's cancelled.
    func compositionDidChange(in view: TextBlockView) {
        controller?.onComposingChange?(isComposing)
        // A composition is typing, which takes away a card a click showed (`apply`): left showing, it would go as the
        // composition lands, which a click into the card's field does too, leaving the keyboard nowhere.
        if view.hasMarkedText() {
            closeClickedLinkCard()
        }
        guard let item = engine.item(of: view), let block = engine.mounted[item] else {
            return
        }
        let widthBefore = view.contentWidth
        let measured = view.layOut(width: block.width)
        // Code doesn't wrap: a composition past its edge widens it instead.
        if abs(measured.height - block.height) > 0.25 || (view.host != nil && view.contentWidth != widthBefore) {
            engine.index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
            engine.mounted[item]?.height = measured.height
            engine.tileBlocks()
        }
    }
}
