import AppKit
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// Links: ⌘K (Insert ▸ Link…) edits the link at the caret or selection, or makes one, in a card over the document
/// (`LinkCard`), which takes the keyboard; a click on a link shows its card too, leaving the keyboard in the text, and
/// ⌘-click opens the link itself (`EditorController.onOpenLink`).
extension BlockListView {
    /// The card being shown: what it edits (leaf `leaf`'s text in `range`, empty at a caret, where a new link's text
    /// goes; the link already there, if any), and its view.
    struct LinkCardSession {
        let host: NSView
        let leaf: Int
        let block: BlockID
        let range: Range<Int>
        let existing: LinkSpec?
        /// The text the link is in as the card opened (its paragraph's, or table cell's, and where that starts), which a
        /// change under it (a Replace from the find bar) leaves stale.
        let text: String
        let textStart: Int
        /// What was selected in the block as the card opened (the click's caret, or ⌘K's selection), which Cancel puts
        /// back.
        let selected: Range<Int>
        /// Whether one of its fields has had the keyboard (⌘K, or a click into one): it holds what's typed there then,
        /// wherever the keyboard goes next (`isLinkCardPassive`).
        var tookKeyboard = false
    }

    /// ⌘K: the card for the link at the caret or the selection, or for a new one over the selection (or at the caret).
    func editLink() {
        commitMarkedText()
        guard let leafIndex = linkableLeaf(), let range = engine.commandRange(),
              let text = shownInlineText(of: leafIndex, covering: range.start.offset..<range.end.offset) else {
            NSSound.beep()
            return
        }
        let selected = range.start.offset..<range.end.offset
        let local = text.local(selected)
        if let found = text.content.link(at: local.lowerBound), local.isEmpty || found.range.overlaps(local) {
            showLinkCard(leaf: leafIndex, range: text.leaf(found.range), existing: found.link, selected: selected, takingKeyboard: true)
        } else {
            showLinkCard(leaf: leafIndex, range: selected, existing: nil, selected: selected, takingKeyboard: true)
        }
    }

    /// The paragraph or heading the caret or selection is in, or the table row it's in within one cell: the only text a
    /// link can be in. Finding the cell reads the row, which a menu asks about as it opens: past `isTooLongToValidate`,
    /// it says a link can go there, and ⌘K beeps if it can't.
    func linkableLeaf() -> Int? {
        guard isEditable, engine.blockSelection == nil, let document = engine.document, let range = engine.commandRange(),
              range.start.index == range.end.index,
              engine.segmented[document.leaves[range.start.index].id] == nil else {
            return nil
        }
        let leafIndex = range.start.index
        let kind = document.leaves[leafIndex].kind
        guard BlockListEngine.isInline(kind)
            || (BlockListEngine.holdsCells(kind)
                && (engine.isTooLongToValidate(leafIndex)
                    || shownInlineText(of: leafIndex, covering: range.start.offset..<range.end.offset) != nil)) else {
            return nil
        }
        return leafIndex
    }

    /// A click, with no drag, on a link's text in `view`: its card shows, the caret staying where the click put it, and
    /// the keyboard in the text (`isLinkCardPassive`).
    func clickedLink(in view: TextBlockView, at offset: Int) {
        guard isEditable, window?.firstResponder === view, view.selectedRange().length == 0, view.link(at: offset) != nil,
              let document = engine.document, let item = engine.item(of: view) else {
            return
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        // A split block's card would follow its first segment.
        guard engine.segmented[document.leaves[leafIndex].id] == nil, let text = shownInlineText(of: leafIndex, covering: offset..<offset),
              let found = text.content.link(at: offset - text.start), found.range.contains(offset - text.start) else {
            return
        }
        let caret = BlockListEngine.modelOffset(view.selectedRange().location, in: view)
        showLinkCard(leaf: leafIndex, range: text.leaf(found.range), existing: found.link, selected: caret..<caret, takingKeyboard: false)
    }

    /// The link card and the slash menu, over the text, as the caret or selection moves.
    func overlaysFollowSelection() {
        linkCardFollowSelection()
        slashMenuFollowSelection()
    }

    /// A card a click showed, which left the keyboard in the text, goes once the caret leaves its link, or a selection
    /// reaches past it.
    func linkCardFollowSelection() {
        guard let card = linkCard, isLinkCardPassive else {
            return
        }
        guard let view = window?.firstResponder as? TextBlockView, let item = engine.item(of: view),
              engine.index.leaf(ofItem: item) == card.leaf else {
            closeLinkCard()
            return
        }
        let range = view.selectedRange()
        let start = BlockListEngine.modelOffset(range.location, in: view)
        let end = BlockListEngine.modelOffset(NSMaxRange(range), in: view)
        if start < card.range.lowerBound || end > card.range.upperBound {
            closeLinkCard()
        }
    }

    /// A card a click showed goes as an edit lands (`apply`): it's over the text as it was. One with the keyboard stays,
    /// and refuses its change if the text under it changed (`applyLink`).
    package func closeClickedLinkCard() {
        if isLinkCardPassive {
            closeLinkCard()
        }
    }

    /// Whether the card shows as a click leaves it, its fields never having had the keyboard: once one has (⌘K, or a
    /// click into one), the card holds what's typed there, wherever the keyboard goes next.
    var isLinkCardPassive: Bool {
        guard let card = linkCard else {
            return false
        }
        return !card.tookKeyboard && !linkCardHasKeyboard
    }

    /// Whether the card's fields have the keyboard.
    var linkCardHasKeyboard: Bool {
        guard let card = linkCard, let responder = window?.firstResponder as? NSView else {
            return false
        }
        return responder.isDescendant(of: card.host)
    }

    /// Leaf `leafIndex`'s content as its view shows it, where the view's offsets count (`BlockListEngine.reconcile`): a save can leave a
    /// block showing a space its model lacks.
    func shownContent(of leafIndex: Int) -> LeafContent? {
        guard var shown = engine.document, leafIndex >= 0, leafIndex < shown.leaves.count else {
            return nil
        }
        engine.reconcile([leafIndex], in: &shown)
        return shown.content(at: leafIndex)
    }

    /// The inline text of leaf `leafIndex` that `range`, in its view's offsets, lies in (`MarkdownDocument.inlineText`),
    /// as the view shows it (`shownContent(of:)`).
    func shownInlineText(of leafIndex: Int, covering range: Range<Int>) -> InlineText? {
        guard var shown = engine.document, leafIndex >= 0, leafIndex < shown.leaves.count else {
            return nil
        }
        engine.reconcile([leafIndex], in: &shown)
        return shown.inlineText(at: leafIndex, covering: range)
    }

    /// ⌘-click on a link's text in `view`: the app opens it. Returns whether there was a link there.
    func openLink(at offset: Int, in view: TextBlockView) -> Bool {
        guard let link = view.link(at: offset) else {
            return false
        }
        controller?.onOpenLink?(link.destination)
        return true
    }

    private func showLinkCard(leaf leafIndex: Int, range: Range<Int>, existing: LinkSpec?, selected: Range<Int>, takingKeyboard: Bool) {
        closeLinkCard()
        guard let document = engine.document, let shown = shownInlineText(of: leafIndex, covering: range) else {
            return
        }
        let content = shown.content
        let local = shown.local(range)
        let units = Array(content.text.utf16)
        let text = String(decoding: units[local.clamped(to: 0..<units.count)], as: UTF16.self)
        let card = LinkCard(
            text: text,
            destination: existing?.destination ?? "",
            editsText: existing != nil || range.isEmpty,
            exists: existing != nil,
            removable: content.canRemoveLink(in: local, references: document.references),
            onApply: { [weak self] text, destination in self?.applyLink(text: text, destination: destination) },
            onRemove: { [weak self] in self?.applyLink(text: nil, destination: nil) },
            onOpen: { [weak self] in
                self?.closeLinkCard(returningCaret: true)
                if let destination = existing?.destination {
                    self?.controller?.onOpenLink?(destination)
                }
            },
            onCancel: { [weak self] in self?.closeLinkCard(returningCaret: true) },
            onFocus: { [weak self] in self?.linkCard?.tookKeyboard = true }
        )
        let host = NSHostingView(rootView: card)
        host.setFrameSize(host.fittingSize)
        addSubview(host)
        linkCard = LinkCardSession(
            host: host,
            leaf: leafIndex,
            block: document.leaves[leafIndex].id,
            range: range,
            existing: existing,
            text: content.text,
            textStart: shown.start,
            selected: selected
        )
        if takingKeyboard {
            // From here, not the card's own focus as it appears, which SwiftUI was seen not to give (the pointer resting
            // where a card just showed a tooltip): its field is the first, where it takes a new link's text, or else
            // the address.
            host.layoutSubtreeIfNeeded()
            let fields = Self.textFields(in: host).filter(\.isEditable)
            if let field = text.isEmpty ? fields.first : fields.last {
                window?.makeFirstResponder(field)
            }
            // Read before the assignment, which holds `linkCard` while it runs.
            let tookKeyboard = linkCardHasKeyboard
            linkCard?.tookKeyboard = tookKeyboard
        } else {
            announceCard(host, destination: existing?.destination ?? "")
        }
        positionLinkCard()
    }

    /// Tells VoiceOver of the card a click showed, in `host`: its fields are VoiceOver's to find, but the keyboard stayed
    /// in the text. Once the click's own notices are read, while the card still shows.
    private func announceCard(_ host: NSView, destination: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, linkCard?.host === host else {
                return
            }
            announce(destination.isEmpty ? "Link card. Command-K edits the link." : "Link card, \(destination). Command-K edits the link.")
        }
    }

    private static func textFields(in view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
    }

    /// Keeps the card beside its link's text as the blocks move (below it, or above when there's no room). Its block
    /// stays mounted while it shows (`mountVisible`): scrolled out of view, a card with the keyboard, holding what's
    /// typed in it, stays at the view's edge, and one a click showed (`isLinkCardPassive`) goes. A card whose link is
    /// gone (its paragraph moved or deleted under it; a reload closes it first) goes, the canvas taking the keyboard it
    /// had.
    func positionLinkCard() {
        guard let card = linkCard else {
            return
        }
        guard let document = engine.document, card.leaf < document.leaves.count, document.leaves[card.leaf].id == card.block,
              let view = engine.mounted[engine.index.firstItem(ofLeaf: card.leaf)]?.view.textBlock else {
            let hadKeyboard = linkCardHasKeyboard
            closeLinkCard()
            if hadKeyboard {
                window?.makeFirstResponder(canvas)
            }
            return
        }
        let location = BlockListEngine.viewLocation(card.range.lowerBound, in: view)
        let anchor = convert(engine.caretRect(in: view, at: location), from: canvas)
        // What shows is below the find bar, while it's over the top.
        var visible = contentView.frame
        visible.size.height -= contentView.contentInsets.top
        if isFlipped {
            visible.origin.y += contentView.contentInsets.top
        }
        let end = convert(engine.caretRect(in: view, at: BlockListEngine.viewLocation(card.range.upperBound, in: view)), from: canvas)
        guard !isLinkCardPassive || anchor.union(end).intersects(visible) else {
            closeLinkCard()
            return
        }
        let size = card.host.frame.size
        let gap: CGFloat = 6
        var origin = NSPoint(x: anchor.minX - 12, y: isFlipped ? anchor.maxY + gap : anchor.minY - gap - size.height)
        let below = isFlipped ? origin.y + size.height <= visible.maxY : origin.y >= visible.minY
        if !below {
            origin.y = isFlipped ? anchor.minY - gap - size.height : anchor.maxY + gap
        }
        origin.x = min(max(origin.x, bounds.minX + 8), bounds.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        card.host.setFrameOrigin(origin)
    }

    /// Takes the card away; `returningCaret`, the keyboard goes back to the text it was opened from, selecting what
    /// was selected there then.
    func closeLinkCard(returningCaret: Bool = false) {
        guard let card = linkCard else {
            return
        }
        linkCard = nil
        card.host.removeFromSuperview()
        if returningCaret {
            if card.selected.isEmpty {
                engine.placeCaret(at: DocumentPosition(index: card.leaf, offset: card.selected.lowerBound))
            } else {
                // Scrolled into view, as `BlockListEngine.placeCaret` puts a caret: a card with the keyboard stays while its link scrolls away.
                engine.reveal(engine.index.firstItem(ofLeaf: card.leaf))
                select(
                    anchor: DocumentPosition(index: card.leaf, offset: card.selected.lowerBound),
                    focus: DocumentPosition(index: card.leaf, offset: card.selected.upperBound)
                )
                if let view = engine.mounted[engine.index.firstItem(ofLeaf: card.leaf)]?.view.textBlock {
                    view.scrollRangeToVisible(view.selectedRange())
                }
            }
        }
    }

    /// The card's Add or Done: the link as the card says (its text, when the card set it, and address); with no address
    /// (Remove Link), the links there go. Refused, the keyboard the card had goes to the document.
    private func applyLink(text: String?, destination: String?) {
        guard let card = linkCard else {
            return
        }
        let hadKeyboard = linkCardHasKeyboard
        closeLinkCard()
        let refuse = { [self] in
            NSSound.beep()
            if hadKeyboard {
                window?.makeFirstResponder(canvas)
            }
        }
        guard let document = engine.document, card.leaf < document.leaves.count, document.leaves[card.leaf].id == card.block,
              let shown = shownInlineText(of: card.leaf, covering: card.range), shown.content.text == card.text,
              shown.start == card.textStart else {
            refuse()
            return
        }
        let content = shown.content
        let local = shown.local(card.range)
        // An address pasted across lines is one address.
        let address = (destination?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").filter { !$0.isNewline }
        // Text Markdown links by itself would come back linked on reload (the card offers no Remove Link there).
        guard !address.isEmpty || content.canRemoveLink(in: local, references: document.references) else {
            refuse()
            return
        }
        let units = Array(content.text.utf16)
        let original = String(decoding: units[local.clamped(to: 0..<units.count)], as: UTF16.self)
        var caret = card.range.upperBound
        // Done with nothing changed changes nothing: setting the link would write it afresh, a reference or `<…>` one
        // as an inline link.
        if destination != nil, let existing = card.existing, existing.destination == address, (text ?? "").isEmpty || text == original {
            engine.placeCaret(at: DocumentPosition(index: card.leaf, offset: caret))
            return
        }
        engine.commitStructural(touching: card.leaf, named: "Link", changing: [card.leaf]) { document in
            // The card's range is in the view's offsets.
            engine.reconcile([card.leaf], in: &document)
            guard !address.isEmpty else {
                document.setLink(nil, in: card.range, at: card.leaf)
                return
            }
            let shown = (text ?? "").isEmpty ? original : text ?? original
            if shown != original || card.range.isEmpty {
                let linked = shown.isEmpty ? address : shown
                caret = document.insertLink(text: linked, destination: address, replacing: card.range, in: card.leaf).upperBound
            } else {
                document.setLink(address, in: card.range, at: card.leaf)
            }
        }
        engine.placeCaret(at: DocumentPosition(index: card.leaf, offset: caret))
    }
}

extension NSTextView {
    /// The character under `event`'s point, when the point is on one (not past a line's end): a block's, or source
    /// mode's.
    func characterIndex(under event: NSEvent) -> Int? {
        characterIndex(at: convert(event.locationInWindow, from: nil))
    }

    /// The character drawn at `point`, in the view.
    func characterIndex(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else {
            return nil
        }
        var point = point
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer, fractionOfDistanceThroughGlyph: nil)
        // Not `numberOfGlyphs`, which would generate a whole long source file's glyphs.
        guard layoutManager.isValidGlyphIndex(glyph),
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else {
            return nil
        }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }
}

extension TextBlockView {
    /// The link the character at `offset` is in.
    func link(at offset: Int) -> LinkSpec? {
        guard let storage = textStorage, offset >= 0, offset < storage.length else {
            return nil
        }
        for (key, value) in storage.attributes(at: offset, effectiveRange: nil) where SemanticAttributes.isSpanKey(key) {
            if let token = value as? SpanToken, case .link(let link) = token.style {
                return link
            }
        }
        return nil
    }
}

extension BlockListView {
    /// After an edit to a link's reference definition (its label, destination, or title), or one defining a note or
    /// leaving one undefined, shows the blocks that name the labels it changed anew, though the edit didn't touch them
    /// (notes too, which show them rendered), and drops kept renders, any of which may show the old links or markers:
    /// `new` reads them through its definitions already (`MarkdownDocument.definitionsChanged`). A note's label is looked
    /// for apart from links': `[ ^x]: /u` defines a link under a note's key. A block shown in segments is shown afresh, as
    /// an edit would show it (`apply`): its segments come from its text, read once. Returns `anchor` shifted past the
    /// items that changes.
    package func reshowRelinked(
        from old: MarkdownDocument,
        to new: MarkdownDocument,
        holding anchor: MarkneatEditorCore.Anchor?
    ) -> MarkneatEditorCore.Anchor? {
        let changed = ChangedLabels(new.references, from: old.references)
        guard !changed.isEmpty else {
            return anchor
        }
        engine.renderCache.removeAll()
        // A segmented block's items share one leaf, read once. A block already waiting to be shown afresh is gone
        // through too: its table's columns stay as they were until forgotten.
        var checked: [Int: Bool] = [:]
        for (item, block) in engine.mounted {
            let leaf = engine.index.leaf(ofItem: item)
            let named = checked[leaf] ?? new.names(changed, at: leaf)
            checked[leaf] = named
            if named {
                engine.mounted[item]?.generation = -1
                // A row's cells may run wider or narrower now, and its table's columns with them.
                _ = engine.forgetTableColumns(ofRow: block)
            }
        }
        guard !engine.segmented.isEmpty else {
            return anchor
        }
        let named = segmentedLeaves(in: new).filter { leaf in
            checked[leaf] ?? new.names(changed, at: leaf)
        }
        var anchor = anchor
        for leaf in named.reversed() where engine.document?.leaves.isIdentical(to: new.leaves) == true {
            anchor = engine.apply(new, from: new, start: leaf, through: leaf + 1, holding: .some(anchor))
        }
        return anchor
    }

    /// The segmented blocks' leaves in `document`, in order: where their hints say (`segmentedLeafHints`), and, for any
    /// whose hint went stale, found in one pass over the leaves, which took 5 ms a keystroke in a note's label over
    /// 100,000 paragraphs.
    private func segmentedLeaves(in document: MarkdownDocument) -> [Int] {
        var leaves: [Int] = []
        var lost: Set<BlockID> = []
        for id in engine.segmented.keys {
            if let hint = engine.segmentedLeafHints[id], hint < document.leaves.count, document.leaves[hint].id == id {
                leaves.append(hint)
            } else {
                lost.insert(id)
            }
        }
        if !lost.isEmpty {
            for (leafIndex, leaf) in document.leaves.enumerated() where lost.contains(leaf.id) {
                leaves.append(leafIndex)
                engine.segmentedLeafHints[leaf.id] = leafIndex
            }
        }
        return leaves.sorted()
    }
}
