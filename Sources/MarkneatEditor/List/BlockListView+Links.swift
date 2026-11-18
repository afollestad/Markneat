import AppKit
import MarkneatKit
import SwiftUI

/// Links: ⌘K (Insert ▸ Link…) edits the link at the caret or selection, or makes one, in a card over the document
/// (`LinkCard`); a click on a link opens its card too, and ⌘-click opens the link itself (`EditorController.onOpenLink`).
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
            showLinkCard(leaf: leafIndex, range: found.range, existing: found.link)
        } else {
            showLinkCard(leaf: leafIndex, range: selected, existing: nil)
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

    /// A click, with no drag, on a link's text in `view`: its card opens, the caret where the click put it.
    func clickedLink(in view: TextBlockView, at offset: Int) {
        guard isEditable, window?.firstResponder === view, view.selectedRange().length == 0, view.link(at: offset) != nil,
              let item = item(of: view) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        guard case .inline(let content) = shownContent(of: leafIndex), let found = content.link(at: offset), found.range.contains(offset) else {
            return
        }
        showLinkCard(leaf: leafIndex, range: found.range, existing: found.link)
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

    private func showLinkCard(leaf leafIndex: Int, range: Range<Int>, existing: LinkSpec?) {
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
            onCancel: { [weak self] in self?.closeLinkCard(returningCaret: true) }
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
            text: content.text
        )
        positionLinkCard()
    }

    /// Keeps the card beside its link's text as the blocks move (below it, or above when there's no room), or closes it
    /// once the text scrolls out of view.
    func positionLinkCard() {
        guard let card = linkCard else {
            return
        }
        guard let document, card.leaf < document.leaves.count, document.leaves[card.leaf].id == card.block,
              let view = mounted[index.firstItem(ofLeaf: card.leaf)]?.view else {
            closeLinkCard()
            return
        }
        let location = Self.viewLocation(card.range.lowerBound, in: view)
        let anchor = convert(caretRect(in: view, at: location), from: canvas)
        let size = card.host.frame.size
        let gap: CGFloat = 6
        var origin = NSPoint(x: anchor.minX - 12, y: isFlipped ? anchor.maxY + gap : anchor.minY - gap - size.height)
        let below = isFlipped ? origin.y + size.height <= bounds.maxY : origin.y >= bounds.minY
        if !below {
            origin.y = isFlipped ? anchor.minY - gap - size.height : anchor.maxY + gap
        }
        origin.x = min(max(origin.x, bounds.minX + 8), bounds.maxX - size.width - 8)
        card.host.setFrameOrigin(origin)
    }

    /// Takes the card away; `returningCaret`, the keyboard goes back to the text it was opened from.
    func closeLinkCard(returningCaret: Bool = false) {
        guard let card = linkCard else {
            return
        }
        linkCard = nil
        card.host.removeFromSuperview()
        if returningCaret {
            placeCaret(at: DocumentPosition(index: card.leaf, offset: card.range.upperBound))
        }
    }

    /// The card's Add or Done: the link as the card says (its text, when the card set it, and address); with no address
    /// (Remove Link), the links there go.
    private func applyLink(text: String?, destination: String?) {
        guard let card = linkCard else {
            return
        }
        closeLinkCard()
        guard let document, card.leaf < document.leaves.count, document.leaves[card.leaf].id == card.block,
              case .inline(let content) = shownContent(of: card.leaf), content.text == card.text else {
            NSSound.beep()
            return
        }
        let address = destination?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Text Markdown links by itself would come back linked on reload (the card offers no Remove Link there).
        guard !address.isEmpty || content.canRemoveLink(in: card.range, references: document.references) else {
            NSSound.beep()
            return
        }
        let units = Array(content.text.utf16)
        let original = String(decoding: units[card.range.clamped(to: 0..<units.count)], as: UTF16.self)
        var caret = card.range.upperBound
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
