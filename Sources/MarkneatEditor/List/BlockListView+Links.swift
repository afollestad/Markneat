import AppKit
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
        /// The block's text as the card opened, which a change under it (a Replace from the find bar) leaves stale.
        let text: String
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
        guard let leafIndex = linkableLeaf(), let range = commandRange(), case .inline(let content) = shownContent(of: leafIndex) else {
            NSSound.beep()
            return
        }
        let selected = range.start.offset..<range.end.offset
        if let found = content.link(at: selected.lowerBound), selected.isEmpty || found.range.overlaps(selected) {
            showLinkCard(leaf: leafIndex, range: found.range, existing: found.link, selected: selected, takingKeyboard: true)
        } else {
            showLinkCard(leaf: leafIndex, range: selected, existing: nil, selected: selected, takingKeyboard: true)
        }
    }

    /// The paragraph or heading the caret or selection is in, when it's in one: the only blocks a link can be in.
    func linkableLeaf() -> Int? {
        guard isEditable, blockSelection == nil, let document, let range = commandRange(), range.start.index == range.end.index,
              Self.isInline(document.leaves[range.start.index].kind), segmented[document.leaves[range.start.index].id] == nil else {
            return nil
        }
        return range.start.index
    }

    /// A click, with no drag, on a link's text in `view`: its card shows, the caret staying where the click put it, and
    /// the keyboard in the text (`isLinkCardPassive`).
    func clickedLink(in view: TextBlockView, at offset: Int) {
        guard isEditable, window?.firstResponder === view, view.selectedRange().length == 0, view.link(at: offset) != nil,
              let document, let item = item(of: view) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        // A split block's card would follow its first segment.
        guard segmented[document.leaves[leafIndex].id] == nil, case .inline(let content) = shownContent(of: leafIndex),
              let found = content.link(at: offset), found.range.contains(offset) else {
            return
        }
        let caret = Self.modelOffset(view.selectedRange().location, in: view)
        showLinkCard(leaf: leafIndex, range: found.range, existing: found.link, selected: caret..<caret, takingKeyboard: false)
    }

    /// A card a click showed, which left the keyboard in the text, goes once the caret leaves its link, or a selection
    /// reaches past it.
    func linkCardFollowSelection() {
        guard let card = linkCard, isLinkCardPassive else {
            return
        }
        guard let view = window?.firstResponder as? TextBlockView, let item = item(of: view), index.leaf(ofItem: item) == card.leaf else {
            closeLinkCard()
            return
        }
        let range = view.selectedRange()
        let start = Self.modelOffset(range.location, in: view)
        let end = Self.modelOffset(NSMaxRange(range), in: view)
        if start < card.range.lowerBound || end > card.range.upperBound {
            closeLinkCard()
        }
    }

    /// A card a click showed goes as an edit lands (`apply`): it's over the text as it was. One with the keyboard stays,
    /// and refuses its change if the text under it changed (`applyLink`).
    func closeClickedLinkCard() {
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

    /// Leaf `leafIndex`'s content as its view shows it, where the view's offsets count (`reconcile`): a save can leave a
    /// block showing a space its model lacks.
    func shownContent(of leafIndex: Int) -> LeafContent? {
        guard var shown = document, leafIndex >= 0, leafIndex < shown.leaves.count else {
            return nil
        }
        reconcile([leafIndex], in: &shown)
        return shown.content(at: leafIndex)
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
        guard let document, case .inline(let content) = shownContent(of: leafIndex) else {
            return
        }
        let units = Array(content.text.utf16)
        let text = String(decoding: units[range.clamped(to: 0..<units.count)], as: UTF16.self)
        let card = LinkCard(
            text: text,
            destination: existing?.destination ?? "",
            editsText: existing != nil || range.isEmpty,
            exists: existing != nil,
            removable: content.canRemoveLink(in: range, references: document.references),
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
        }
        positionLinkCard()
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
        guard let document, card.leaf < document.leaves.count, document.leaves[card.leaf].id == card.block,
              let view = mounted[index.firstItem(ofLeaf: card.leaf)]?.view else {
            let hadKeyboard = linkCardHasKeyboard
            closeLinkCard()
            if hadKeyboard {
                window?.makeFirstResponder(canvas)
            }
            return
        }
        let location = Self.viewLocation(card.range.lowerBound, in: view)
        let anchor = convert(caretRect(in: view, at: location), from: canvas)
        // What shows is below the find bar, while it's over the top.
        var visible = contentView.frame
        visible.size.height -= contentView.contentInsets.top
        if isFlipped {
            visible.origin.y += contentView.contentInsets.top
        }
        let end = convert(caretRect(in: view, at: Self.viewLocation(card.range.upperBound, in: view)), from: canvas)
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
                placeCaret(at: DocumentPosition(index: card.leaf, offset: card.selected.lowerBound))
            } else {
                // Scrolled into view, as `placeCaret` puts a caret: a card with the keyboard stays while its link scrolls away.
                reveal(index.firstItem(ofLeaf: card.leaf))
                select(
                    anchor: DocumentPosition(index: card.leaf, offset: card.selected.lowerBound),
                    focus: DocumentPosition(index: card.leaf, offset: card.selected.upperBound)
                )
                if let view = mounted[index.firstItem(ofLeaf: card.leaf)]?.view {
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
        guard let document, card.leaf < document.leaves.count, document.leaves[card.leaf].id == card.block,
              case .inline(let content) = shownContent(of: card.leaf), content.text == card.text else {
            refuse()
            return
        }
        // An address pasted across lines is one address.
        let address = (destination?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").filter { !$0.isNewline }
        // Text Markdown links by itself would come back linked on reload (the card offers no Remove Link there).
        guard !address.isEmpty || content.canRemoveLink(in: card.range, references: document.references) else {
            refuse()
            return
        }
        let units = Array(content.text.utf16)
        let original = String(decoding: units[card.range.clamped(to: 0..<units.count)], as: UTF16.self)
        var caret = card.range.upperBound
        // Done with nothing changed changes nothing: setting the link would write it afresh, a reference or `<…>` one
        // as an inline link.
        if destination != nil, let existing = card.existing, existing.destination == address, (text ?? "").isEmpty || text == original {
            placeCaret(at: DocumentPosition(index: card.leaf, offset: caret))
            return
        }
        commitStructural(touching: card.leaf, named: "Link", changing: [card.leaf]) { document in
            // The card's range is in the view's offsets.
            reconcile([card.leaf], in: &document)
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
        placeCaret(at: DocumentPosition(index: card.leaf, offset: caret))
    }
}

extension TextBlockView {
    /// The character under `event`'s point, when the point is on one (not past a line's end).
    func characterIndex(under event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else {
            return nil
        }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else {
            return nil
        }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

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
    /// After an edit to a link's reference definition (its label, destination, or title), shows the blocks that name the
    /// labels it changed anew, though the edit didn't touch them, and drops kept renders, any of which may show the old
    /// links: `new` reads them through its definitions already (`MarkdownDocument.definitionsChanged`).
    func reshowRelinked(from old: MarkdownDocument, to new: MarkdownDocument) {
        let labels = new.references.labels(changedFrom: old.references)
        guard !labels.isEmpty else {
            return
        }
        renderCache.removeAll()
        // A segmented block's items share one leaf, read once. A block already waiting to be shown afresh is gone
        // through too: its table's columns stay as they were until forgotten.
        var names: [Int: Bool] = [:]
        for (item, block) in mounted {
            let leaf = index.leaf(ofItem: item)
            let named = names[leaf] ?? new.namesReference(to: labels, at: leaf)
            names[leaf] = named
            if named {
                mounted[item]?.generation = -1
                // A row's cells may run wider or narrower now, and its table's columns with them.
                _ = forgetTableColumns(ofRow: block)
            }
        }
    }
}
