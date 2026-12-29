import Foundation
import MarkneatKit

/// Links: ⌘K (Insert ▸ Link…) edits the link at the caret or selection, or makes one, in a card over the document
/// (`LinkCard`), which takes the keyboard; a click on a link shows its card too, leaving the keyboard in the text, and
/// ⌘-click opens the link itself (`EditorController.onOpenLink`).
extension BlockListEngine {
    /// The card being shown: what it edits (leaf `leaf`'s text in `range`, empty at a caret, where a new link's text
    /// goes; the link already there, if any), and its view.
    package struct LinkCardSession {
        package let overlay: any ListOverlay
        let leaf: Int
        let block: BlockID
        let range: Range<Int>
        package let existing: LinkSpec?
        /// The text the link is in as the card opened (its paragraph's, or table cell's, and where that starts), which a
        /// change under it (a Replace from the find bar) leaves stale.
        let text: String
        let textStart: Int
        /// What was selected in the block as the card opened (the click's caret, or ⌘K's selection), which Cancel puts
        /// back.
        let selected: Range<Int>
        /// Whether `selected` was made leftward, which it's put back as.
        let selectedBackward: Bool
        /// Whether one of its fields has had the keyboard (⌘K, or a click into one): it holds what's typed there then,
        /// wherever the keyboard goes next (`isLinkCardPassive`).
        var tookKeyboard = false
    }

    /// ⌘K: the card for the link at the caret or the selection, or for a new one over the selection (or at the caret).
    package func editLink() {
        host.commitMarkedText()
        guard let leafIndex = linkableLeaf(), let range = commandRange(),
              let text = shownInlineText(of: leafIndex, covering: range.start.offset..<range.end.offset) else {
            host.beep()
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
    package func linkableLeaf() -> Int? {
        guard isEditable, blockSelection == nil, let document, let range = commandRange(),
              range.start.index == range.end.index,
              segmented[document.leaves[range.start.index].id] == nil else {
            return nil
        }
        let leafIndex = range.start.index
        let kind = document.leaves[leafIndex].kind
        guard BlockListEngine.isInline(kind)
            || (BlockListEngine.holdsCells(kind)
                && (isTooLongToValidate(leafIndex)
                    || shownInlineText(of: leafIndex, covering: range.start.offset..<range.end.offset) != nil)) else {
            return nil
        }
        return leafIndex
    }

    /// A click, with no drag, on a link's text in `view`: its card shows, the caret staying where the click put it, and
    /// the keyboard in the text (`isLinkCardPassive`).
    package func clickedLink(in view: any BlockTextHosting, at offset: Int) {
        guard isEditable, host.hasKeyboard(view), view.textSelection.length == 0, view.link(at: offset) != nil,
              let document, let item = item(of: view) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        // A split block's card would follow its first segment.
        guard segmented[document.leaves[leafIndex].id] == nil, let text = shownInlineText(of: leafIndex, covering: offset..<offset),
              let found = text.content.link(at: offset - text.start), found.range.contains(offset - text.start) else {
            return
        }
        let caret = modelOffset(view.textSelection.location, in: view)
        showLinkCard(leaf: leafIndex, range: text.leaf(found.range), existing: found.link, selected: caret..<caret, takingKeyboard: false)
    }

    package func closeOverlays() {
        closeLinkCard()
        closeSlashMenu()
    }

    /// The link card and the slash menu, over the text, as the caret or selection moves.
    package func overlaysFollowSelection() {
        linkCardFollowSelection()
        slashMenuFollowSelection()
    }

    /// A card a click showed, which left the keyboard in the text, goes once the caret leaves its link, or a selection
    /// reaches past it.
    private func linkCardFollowSelection() {
        guard let card = linkCard, isLinkCardPassive else {
            return
        }
        guard let view = host.keyboardView, let item = item(of: view),
              index.leaf(ofItem: item) == card.leaf else {
            closeLinkCard()
            return
        }
        let range = view.textSelection
        let start = modelOffset(range.location, in: view)
        let end = modelOffset(NSMaxRange(range), in: view)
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

    /// An open card goes as Writing Tools turn off, which a field being edited wouldn't follow. Later, as it may be
    /// SwiftUI's update turning them off, in which iOS can't move the keyboard.
    func closeLinkCardIfWritingToolsAreOff() {
        // Held, it could outlive its view, as where a locked note's gives way to the lock screen, and `host` with it.
        Task { [weak self] in
            if let self, !allowsWritingTools {
                closeLinkCard(returningCaret: linkCardHasKeyboard)
            }
        }
    }

    /// Whether the card shows as a click leaves it, its fields never having had the keyboard: once one has (⌘K, or a
    /// click into one), the card holds what's typed there, wherever the keyboard goes next.
    package var isLinkCardPassive: Bool {
        guard let card = linkCard else {
            return false
        }
        return !card.tookKeyboard && !linkCardHasKeyboard
    }

    /// Whether the card's fields have the keyboard.
    package var linkCardHasKeyboard: Bool {
        linkCard?.overlay.hasKeyboard == true
    }

    /// ⌘-click on a link's text in `view`: the app opens it. Returns whether there was a link there.
    package func openLink(at offset: Int, in view: any BlockTextHosting) -> Bool {
        guard let link = view.link(at: offset) else {
            return false
        }
        controller?.onOpenLink?(link.destination)
        return true
    }

    private func showLinkCard(leaf leafIndex: Int, range: Range<Int>, existing: LinkSpec?, selected: Range<Int>, takingKeyboard: Bool) {
        let backward = !selected.isEmpty && selectionIsBackward()
        closeLinkCard()
        guard let document, let shown = shownInlineText(of: leafIndex, covering: range) else {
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
            allowsWritingTools: allowsWritingTools,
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
        let overlay = host.showOverlay(card)
        linkCard = LinkCardSession(
            overlay: overlay,
            leaf: leafIndex,
            block: document.leaves[leafIndex].id,
            range: range,
            existing: existing,
            text: content.text,
            textStart: shown.start,
            selected: selected,
            selectedBackward: backward
        )
        // Placed before a field takes the keyboard, which iOS's scroller scrolls to show; as one that will, so a link
        // out of view keeps it.
        linkCard?.tookKeyboard = takingKeyboard
        positionLinkCard()
        guard linkCard?.overlay === overlay else {
            return
        }
        if takingKeyboard {
            giveKeyboard(to: overlay, atAddress: !text.isEmpty)
        } else {
            announceCard(overlay, destination: existing?.destination ?? "")
        }
    }

    /// From here, not the card's own focus as it appears, which SwiftUI was seen not to give (the pointer resting where a
    /// card just showed a tooltip): its field is the first, where it takes a new link's text, or else the address.
    private func giveKeyboard(to card: any ListOverlay, atAddress: Bool) {
        card.focusField(last: atAddress)
        // Read before the assignment, which holds `linkCard` while it runs.
        let tookKeyboard = linkCardHasKeyboard
        linkCard?.tookKeyboard = tookKeyboard
    }

    /// Tells VoiceOver of the card a click showed, `overlay`: its fields are VoiceOver's to find, but the keyboard stayed
    /// in the text. Once the click's own notices are read, while the card still shows.
    private func announceCard(_ overlay: any ListOverlay, destination: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, linkCard?.overlay === overlay else {
                return
            }
            host.announce(destination.isEmpty ? "Link card. Command-K edits the link." : "Link card, \(destination). Command-K edits the link.")
        }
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
                host.giveKeyboardToCanvas()
            }
            return
        }
        let location = viewLocation(card.range.lowerBound, in: view)
        let anchor = caretRect(in: view, at: location)
        var visible = host.viewport
        visible.origin.y = visibleTop
        visible.size.height = visibleBottom - visibleTop
        let end = caretRect(in: view, at: viewLocation(card.range.upperBound, in: view))
        guard !isLinkCardPassive || anchor.union(end).intersects(visible) else {
            closeLinkCard()
            return
        }
        let size = card.overlay.size
        let gap: CGFloat = 6
        var origin = CGPoint(x: anchor.minX - 12, y: anchor.maxY + gap)
        if origin.y + size.height > visible.maxY {
            origin.y = anchor.minY - gap - size.height
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        host.place(card.overlay, at: CGRect(origin: origin, size: size))
    }

    /// Takes the card away; `returningCaret`, the keyboard goes back to the text it was opened from, selecting what
    /// was selected there then.
    package func closeLinkCard(returningCaret: Bool = false) {
        guard let card = linkCard else {
            return
        }
        linkCard = nil
        card.overlay.removeFromSuperview()
        if returningCaret {
            if card.selected.isEmpty {
                placeCaret(at: DocumentPosition(index: card.leaf, offset: card.selected.lowerBound))
            } else {
                // Scrolled into view, as `BlockListEngine.placeCaret` puts a caret: a card with the keyboard stays while its link scrolls away.
                reveal(index.firstItem(ofLeaf: card.leaf))
                select(
                    from: DocumentPosition(index: card.leaf, offset: card.selected.lowerBound),
                    to: DocumentPosition(index: card.leaf, offset: card.selected.upperBound),
                    backward: card.selectedBackward
                )
                if let view = mounted[index.firstItem(ofLeaf: card.leaf)]?.view {
                    view.scrollListToShow(view.textSelection)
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
            host.beep()
            if hadKeyboard {
                host.giveKeyboardToCanvas()
            }
        }
        guard let document, card.leaf < document.leaves.count, document.leaves[card.leaf].id == card.block,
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
        let linked = linkedDestination(for: address, existing: card.existing)
        // Done with nothing changed changes nothing: setting the link would write it afresh, a reference or `<…>` one
        // as an inline link.
        if destination != nil, let existing = card.existing, existing.destination == linked, (text ?? "").isEmpty || text == original {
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
                let label = shown.isEmpty ? address : shown
                caret = document.insertLink(text: label, destination: linked, replacing: card.range, in: card.leaf).upperBound
            } else {
                document.setLink(linked, in: card.range, at: card.leaf)
            }
        }
        placeCaret(at: DocumentPosition(index: card.leaf, offset: caret))
    }

    /// The destination to save for the card's `address`. One left as it was stays: it may be a path that only looks like a
    /// web address.
    private func linkedDestination(for address: String, existing: LinkSpec?) -> String {
        guard address != existing?.destination else {
            return address
        }
        return LinkTarget.destination(typed: address) { name in
            imageDirectory.map { FileManager.default.fileExists(atPath: $0.appending(path: name).path) } ?? false
        }
    }
}

extension BlockTextHosting {
    /// The link the character at `offset` is in.
    package func link(at offset: Int) -> LinkSpec? {
        guard let storage = blockStorage, offset >= 0, offset < storage.length else {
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

extension BlockListEngine {
    /// After an edit to a link's reference definition (its label, destination, or title), or one defining a note or
    /// leaving one undefined, shows the blocks that name the labels it changed anew, though the edit didn't touch them
    /// (notes too, which show them rendered), and drops kept renders, any of which may show the old links or markers:
    /// `new` reads them through its definitions already (`MarkdownDocument.definitionsChanged`). A note's label is looked
    /// for apart from links': `[ ^x]: /u` defines a link under a note's key. A block shown in segments is shown afresh, as
    /// an edit would show it (`apply`): its segments come from its text, read once. Returns `anchor` shifted past the
    /// items that changes.
    func reshowRelinked(
        from old: MarkdownDocument,
        to new: MarkdownDocument,
        holding anchor: Anchor?
    ) -> Anchor? {
        let changed = ChangedLabels(new.references, from: old.references)
        guard !changed.isEmpty else {
            return anchor
        }
        renderCache.removeAll()
        // A segmented block's items share one leaf, read once. A block already waiting to be shown afresh is gone
        // through too: its table's columns stay as they were until forgotten.
        var checked: [Int: Bool] = [:]
        for (item, block) in mounted {
            let leaf = index.leaf(ofItem: item)
            let named = checked[leaf] ?? new.names(changed, at: leaf)
            checked[leaf] = named
            if named {
                mounted[item]?.generation = -1
                // A row's cells may run wider or narrower now, and its table's columns with them.
                _ = forgetTableColumns(ofRow: block)
            }
        }
        guard !segmented.isEmpty else {
            return anchor
        }
        let named = segmentedLeaves(in: new).filter { leaf in
            checked[leaf] ?? new.names(changed, at: leaf)
        }
        var anchor = anchor
        for leaf in named.reversed() where document?.leaves.isIdentical(to: new.leaves) == true {
            anchor = apply(new, from: new, start: leaf, through: leaf + 1, holding: .some(anchor))
        }
        return anchor
    }

    /// The segmented blocks' leaves in `document`, in order: where their hints say (`segmentedLeafHints`), and, for any
    /// whose hint went stale, found in one pass over the leaves, which took 5 ms a keystroke in a note's label over
    /// 100,000 paragraphs.
    func segmentedLeaves(in document: MarkdownDocument) -> [Int] {
        var leaves: [Int] = []
        var lost: Set<BlockID> = []
        for id in segmented.keys {
            if let hint = segmentedLeafHints[id], hint < document.leaves.count, document.leaves[hint].id == id {
                leaves.append(hint)
            } else {
                lost.insert(id)
            }
        }
        if !lost.isEmpty {
            for (leafIndex, leaf) in document.leaves.enumerated() where lost.contains(leaf.id) {
                leaves.append(leafIndex)
                segmentedLeafHints[leaf.id] = leafIndex
            }
        }
        return leaves.sorted()
    }
}
