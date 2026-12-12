import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The canvas's text area (`BlockListCanvas+Accessibility.swift`), answered from the model: offsets are `DocumentText`'s,
/// as find's are, so VoiceOver reads every block, mounted or not; where a block is laid out, its view places the text.
extension BlockListView {
    /// How much of the document's text is its accessibility value, at most, in UTF-16 units. VoiceOver reads the text by
    /// ranges and lines; a whole 100 MB document read as one string would take seconds to gather, on each edit.
    static let accessibilityValueLimit = 100_000
    /// How long a block the accessibility value reads into, at most, in UTF-16 units; it stops before a longer one.
    /// VoiceOver asks for the value again after each word typed or character deleted, and a block's text is read whole:
    /// a styled paragraph this long takes about 5 ms.
    static let accessibilityValueBlockLimit = 262_144
    /// How much of a long block's text one style range covers, at most, in UTF-16 units (`accessibilityStyleRange`).
    static let accessibilityStyleRangeLimit = 4_096

    /// The document's text as VoiceOver reads it, through the cache that keeps a long block's text between queries.
    var accessibleText: DocumentText? {
        engine.document.map { DocumentText($0, cache: accessibilityTextCache) }
    }

    /// The document's text up to `accessibilityValueLimit`, or to the first block too long to read on each edit
    /// (`accessibilityValueBlockLimit`), kept until the next edit.
    func accessibilityText() -> String {
        if let accessibilityValueCache {
            return accessibilityValueCache
        }
        guard let document = engine.document else {
            return ""
        }
        var end = 0
        for leaf in document.leaves {
            let length = leaf.summary.displayLength
            guard length < Self.accessibilityValueBlockLimit, end < Self.accessibilityValueLimit else {
                break
            }
            end += length + 1
        }
        let value = DocumentText(document).string(in: 0..<min(end, Self.accessibilityValueLimit))
        accessibilityValueCache = value
        return value
    }

    /// What's selected, in the text's offsets: whole blocks (`blockSelection`), the list's selection, or a block's own
    /// selection or caret.
    func accessibilitySelectedRange() -> NSRange {
        guard let document = engine.document else {
            return NSRange(location: 0, length: 0)
        }
        if let blockSelection = engine.blockSelection, blockSelection.range.upperBound <= document.leaves.count {
            let text = DocumentText(document)
            let start = text.start(ofLeaf: blockSelection.range.lowerBound)
            let last = blockSelection.range.upperBound - 1
            return NSRange(location: start, length: text.start(ofLeaf: last) + engine.length(ofLeaf: last) - start)
        }
        return findSelectedRange()
    }

    /// The end of the selection that moves as it's extended, whose line VoiceOver reads.
    func accessibilityInsertionPoint() -> Int {
        let range = accessibilitySelectedRange()
        if let selection = engine.selection {
            return selection.focus < selection.anchor ? range.location : NSMaxRange(range)
        }
        if let view = window?.firstResponder as? TextBlockView, view.selectedRange().length > 0,
           let anchor = view.selectionAnchor, anchor != view.selectedRange().location {
            return range.location
        }
        return NSMaxRange(range)
    }

    /// Takes the keyboard for the document as VoiceOver focuses it, without scrolling: the list's selection keeps it (one
    /// a find match made in a block going into that block's view, where typing goes on from it); the block that last
    /// had the keyboard takes it back, with what it shows selected, while it shows on screen; or the caret goes to the
    /// first block on screen, where a person who scrolled away since is reading.
    func takeKeyboardForAccessibility() {
        guard engine.document != nil, engine.index.count > 0 else {
            window?.makeFirstResponder(canvas)
            return
        }
        if let selection = engine.selection {
            select(anchor: selection.anchor, focus: selection.focus)
            return
        }
        if engine.blockSelection != nil {
            window?.makeFirstResponder(canvas)
            return
        }
        if let block = engine.keyboardBlock, engine.item(of: block) != nil,
           block.frameInList.maxY > engine.visibleTop, block.frameInList.minY < contentView.bounds.maxY {
            if block.isEditable {
                window?.makeFirstResponder(block.textBlock)
            } else if let caret = engine.caretPosition(in: block) {
                // A rendered block, which shows its source again for the caret.
                engine.placeCaretOrTakeKeyboard(at: caret)
            }
            return
        }
        engine.placeCaretInView()
        // No block's top on screen: the block filling the view takes it, at its first character there, when it shows
        // its text (a rendered block would show its source instead, the reader's place moving).
        let item = engine.index.item(at: Double(engine.visibleTop - engine.columnGeometry().top))
        guard isEditable, window?.firstResponder === canvas, engine.holdsCaret(engine.index.leaf(ofItem: item)),
              let view = engine.mounted[item]?.view.textBlock else {
            return
        }
        let top = view.convert(NSPoint(x: view.textContainerOrigin.x, y: engine.visibleTop), from: canvas)
        engine.restoreCaret(at: DocumentPosition(index: engine.index.leaf(ofItem: item), offset: view.characterIndexForInsertion(at: top)))
    }

    /// Selects `range` of the text, or puts the caret at its start, as VoiceOver asks (a heading the rotor found).
    func selectAccessibilityRange(_ range: NSRange) {
        guard let document = engine.document, range.location != NSNotFound else {
            return
        }
        let current = accessibilitySelectedRange()
        let range = accessibilityRangeOfCharacters(in: range, from: current)
        guard !NSEqualRanges(range, current) else {
            return
        }
        let text = DocumentText(document)
        // The string's end is the last block's end, which the break after it stands for.
        let last = max(text.length - 1, 0)
        guard let start = text.position(at: min(range.location, last)), let end = text.position(at: min(NSMaxRange(range), last)) else {
            return
        }
        // Shown and mounted first, so a range in one block is selected in it, which keeps the keyboard in text, where the
        // view shows it: a space or two along from the model's text, when it shows spaces a save dropped. A block can be
        // mounted off screen, kept for a selection's end; one partly on screen stays where it is.
        let item = engine.index.firstItem(ofLeaf: start.index)
        if engine.mounted[item].map({ !contentView.bounds.intersects($0.view.textBlock.frameInList) }) ?? true {
            engine.reveal(item)
        }
        if range.length == 0 {
            engine.placeCaretOrTakeKeyboard(at: engine.shownPosition(ofModel: start))
        } else {
            // Its other end too, where it is.
            // Empty once clamped to the document's end, it's empty where that shows (`selectFound`).
            engine.mountingInPlace(ofLeaf: end.index) {
                let shownStart = engine.shownPosition(ofModel: start)
                select(anchor: shownStart, focus: end == start ? shownStart : engine.shownPosition(ofModel: end, endingRange: true))
            }
        }
    }

    /// Puts `string` in place of the selection, as typing it would: an assistive app's text insertion, or text a
    /// service returns (`BlockListCanvas+Services.swift`). Within a block, it's typed into the block's view, joining the
    /// run of typing there; text that splits blocks (a line feed in a paragraph), or goes over a selection across
    /// blocks, is one step of its own, each line feed splitting as Return does (at a list item's end, the next line
    /// starts an item after the item's nested blocks; with `keepingOffsets`, it's refused there instead, for a caller
    /// that put the text where it must go). A selection holding a block typing can't go into (code, a table) goes first,
    /// as typing over it would take it, and the text then goes in at the caret, the two one undo step.
    @discardableResult
    func insertOverSelection(_ string: String, keepingOffsets: Bool = false) -> Bool {
        guard isEditable else {
            return false
        }
        // A Writing Tools session under way becomes its own step first, not part of this one.
        writingTools.personWillEdit()
        var inserted = false
        engine.history.asOneStep {
            inserted = insertOverSelection(lines: string, keepingOffsets: keepingOffsets)
        }
        return inserted
    }

    private func insertOverSelection(lines string: String, keepingOffsets: Bool) -> Bool {
        // A composition lands first, so the selection's places are in the text it's typed into.
        commitMarkedText()
        // Every kind of line ending is a line feed here, as typing makes it.
        let string = string.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
        guard let document = engine.document else {
            return false
        }
        if engine.selection == nil, engine.blockSelection == nil, let view = window?.firstResponder as? TextBlockView,
           !string.contains("\n") || !view.isInline || view.tableLook != nil {
            view.insertText(string, replacementRange: view.selectedRange())
            return true
        }
        guard let (start, end) = engine.blockSelection.map({ blocks in
            (DocumentPosition(index: blocks.range.lowerBound, offset: 0),
             DocumentPosition(index: blocks.range.upperBound - 1, offset: engine.length(ofLeaf: blocks.range.upperBound - 1)))
        }) ?? engine.selectedRange() else {
            return false
        }
        // A selection's ends count in the text the views show (`BlockListEngine.reconcile`); whole blocks', in the document's.
        let shownEnds = engine.blockSelection == nil ? [start.index, end.index] : []
        var trial = document
        engine.reconcile(shownEnds, in: &trial)
        guard trial.replaceText(from: start, to: end, with: string, keepingOffsets: keepingOffsets) != nil else {
            // Typing over it takes the selection whole; the text then goes in where it was.
            if !keepingOffsets, engine.selection != nil, engine.replaceSelection() != nil, engine.selection == nil {
                return insertOverSelection(lines: string, keepingOffsets: false)
            }
            NSSound.beep()
            return false
        }
        var caret: DocumentPosition?
        let committed = engine.commitStructural(
            touching: start.index,
            selection: engine.selection,
            blocks: engine.blockSelection,
            diffing: true
        ) { document in
            engine.reconcile(shownEnds, in: &document)
            // Whole blocks' end counts in this view's document, which the committed one can lack blanks of.
            if engine.blockSelection != nil {
                engine.takeModelText(ofLeaves: [end.index], into: &document)
            }
            caret = document.replaceText(from: start, to: end, with: string, keepingOffsets: keepingOffsets)
        }
        if committed, let caret {
            engine.placeCaretOrTakeKeyboard(at: caret)
        }
        return committed
    }

    // MARK: - Geometry

    /// Where `range` of the text shows, on screen: its lines, in a block laid out with the caret's text; the whole block
    /// elsewhere. A range across blocks spans from where its first block's part shows to where its last one's does.
    func accessibilityScreenFrame(for range: NSRange) -> NSRect {
        guard let window, let rect = canvasRect(for: range) else {
            return .zero
        }
        return window.convertToScreen(canvas.convert(rect, to: nil))
    }

    /// Where `range` of the text shows, in the canvas (`accessibilityScreenFrame(for:)`); `nil` with no document.
    func canvasRect(for range: NSRange) -> NSRect? {
        guard let document = engine.document, range.location != NSNotFound, engine.index.count > 0 else {
            return nil
        }
        let text = DocumentText(document)
        guard let (first, firstStart) = text.leaf(containing: min(range.location, max(text.length - 1, 0))) else {
            return nil
        }
        let (last, lastStart) = text.leaf(containing: max(NSMaxRange(range) - 1, range.location)) ?? (first, firstStart)
        if first == last {
            return canvasRect(ofLeaf: first, local: NSRange(location: range.location - firstStart, length: range.length))
        }
        let head = canvasRect(ofLeaf: first, local: NSRange(location: range.location - firstStart, length: engine.length(ofLeaf: first)))
        let tail = canvasRect(ofLeaf: last, local: NSRange(location: 0, length: NSMaxRange(range) - lastStart))
        return head.union(tail)
    }

    /// Where item `item`'s segment of leaf `leafIndex` starts in its text (`visibleFindRanges()`): its start for a leaf
    /// shown whole, and past the break after its text for an item past its last segment.
    func segmentStart(ofItem item: Int, inLeaf leafIndex: Int) -> Int {
        let length = engine.length(ofLeaf: leafIndex)
        guard let document = engine.document, let segments = engine.segmented[document.leaves[leafIndex].id] else {
            return item > engine.index.firstItem(ofLeaf: leafIndex) ? length + 1 : 0
        }
        let segment = item - engine.index.firstItem(ofLeaf: leafIndex)
        return segment >= segments.segmentCount ? length + 1 : min(segments.utf16Offset(ofSegment: segment), length)
    }

    /// Where `local`, a range of leaf `leafIndex`'s text, shows in the canvas.
    private func canvasRect(ofLeaf leafIndex: Int, local: NSRange) -> NSRect {
        let geometry = engine.columnGeometry()
        let top = engine.blockTop(ofLeaf: leafIndex, geometry)
        let whole = NSRect(x: geometry.leading, y: top, width: geometry.width, height: engine.blockBottom(ofLeaf: leafIndex, geometry) - top)
        guard engine.holdsCaret(leafIndex), let view = engine.mounted[engine.index.firstItem(ofLeaf: leafIndex)]?.view.textBlock,
              let layoutManager = view.layoutManager, let container = view.textContainer, layoutManager.numberOfGlyphs > 0 else {
            return whole
        }
        let lower = engine.shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: local.location)).offset
        let upper = local.length == 0 ? lower
            : engine.shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: NSMaxRange(local)), endingRange: true).offset
        let start = BlockListEngine.viewLocation(lower, in: view)
        let end = BlockListEngine.viewLocation(upper, in: view)
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: start, length: max(end - start, 0)), actualCharacterRange: nil)
        var rect: NSRect
        if glyphs.length > 0 {
            rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
        } else {
            // A caret's place: a sliver at the edge of the glyph it's beside.
            let glyph = min(glyphs.location, layoutManager.numberOfGlyphs - 1)
            let beside = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            rect = NSRect(x: glyphs.location > glyph ? beside.maxX : beside.minX, y: beside.minY, width: 1, height: beside.height)
        }
        rect = rect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        return canvas.convert(rect, from: view)
    }

    /// The character at a point on screen, as a range of the text: in a block laid out with the caret's text, the one
    /// there; elsewhere, its block's first.
    func accessibilityRange(atScreenPoint point: NSPoint) -> NSRange {
        guard let window, let document = engine.document, engine.index.count > 0 else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let local = canvas.convert(window.convertPoint(fromScreen: point), from: nil)
        let item = engine.index.item(at: Double(local.y - engine.columnGeometry().top))
        let leafIndex = engine.index.leaf(ofItem: item)
        var offset = 0
        if engine.holdsCaret(leafIndex), let view = engine.mounted[item]?.view.textBlock {
            let shown = BlockListEngine.modelOffset(view.characterIndexForInsertion(at: view.convert(local, from: canvas)), in: view)
            offset = engine.modelPosition(ofShown: DocumentPosition(index: leafIndex, offset: shown)).offset
        }
        return accessibilityCharacterRange(at: DocumentText(document).start(ofLeaf: leafIndex) + offset)
    }

    // MARK: - Attributes

    /// `range` of the text with what VoiceOver says about it: a list item's marker (a task's box, as checked or not),
    /// and the links, images, footnote markers and notes' openings in it, as elements of their own.
    func accessibilityAttributedText(in range: NSRange) -> NSAttributedString? {
        guard let document = engine.document, let text = accessibleText, let bounds = Range(range) else {
            return nil
        }
        let result = NSMutableAttributedString(string: text.string(in: bounds))
        guard result.length > 0, var (leafIndex, start) = text.leaf(containing: range.location) else {
            return result
        }
        while start < NSMaxRange(range), leafIndex < document.leaves.count {
            describe(leafIndex, startingAt: start, in: result, from: range.location, document: document)
            start += engine.length(ofLeaf: leafIndex) + 1
            leafIndex += 1
        }
        return result
    }

    /// Adds leaf `leafIndex`'s attributes to `string`, the text from `location`, where the leaf's text starts at `start`
    /// (before the string's start when that's before `location`).
    private func describe(
        _ leafIndex: Int, startingAt start: Int, in string: NSMutableAttributedString, from location: Int, document: MarkdownDocument
    ) {
        let shift = start - location
        let whole = NSRange(location: 0, length: string.length)
        let leaf = document.leaves[leafIndex]
        if shift >= 0, case .listItem(let item) = leaf.containers.frames.last,
           !(leafIndex > 0 && document.leaves[leafIndex - 1].containers.frames.contains { $0.id == item.itemID }) {
            let depth = leaf.containers.frames.count { $0.listItem != nil } - 1
            let number = item.marker.isOrdered ? engine.displayNumber(of: item, atDepth: leaf.containers.depth - 1, leaf: leafIndex) : nil
            let prefix = item.task.map { $0 ? "checked" : "unchecked" } ?? BlockRenderer.marker(for: item, depth: depth, number: number)
            let first = NSRange(location: shift, length: min(max(engine.length(ofLeaf: leafIndex), 1), string.length - shift))
            string.addAttribute(.accessibilityListItemPrefix, value: NSAttributedString(string: prefix), range: first)
            string.addAttribute(.accessibilityListItemLevel, value: depth, range: first)
        }
        // A long block's spans would take reading it all; its text says enough.
        guard leaf.summary.displayLength < LeafTextCache.threshold else {
            return
        }
        // A note's opening, `[^label]:`, is a link back to where it's named, as its `↩︎` is to the pointer.
        for opening in document.footnoteOpenings(in: leaf) {
            let range = NSIntersectionRange(NSRange(location: shift + opening.range.lowerBound, length: opening.range.count), whole)
            guard range.length > 0 else {
                continue
            }
            let place = NSRange(location: start + opening.range.lowerBound, length: opening.range.count)
            let element = inlineElement(.link, label: "Back to reference", range: place, press: .backlink(opening.label))
            string.addAttribute(.accessibilityLink, value: element, range: range)
        }
        for (offset, inline) in Self.inlineParts(of: document.content(at: leafIndex)) {
            for span in inline.spans {
                let range = NSIntersectionRange(NSRange(location: shift + offset + span.range.lowerBound, length: span.range.count), whole)
                guard range.length > 0 else {
                    continue
                }
                let place = NSRange(location: start + offset + span.range.lowerBound, length: span.range.count)
                switch span.style {
                case .link(let link):
                    let label = (inline.text as NSString).substring(with: NSRange(span.range))
                    let element = inlineElement(.link, label: label, range: place, press: .open(link.destination))
                    string.addAttribute(.accessibilityLink, value: element, range: range)
                case .image(let image):
                    let element = inlineElement(.image, label: image.alt.isEmpty ? "Image" : image.alt, range: place, press: nil)
                    string.addAttribute(.accessibilityAttachment, value: element, range: range)
                case .footnoteReference(let label):
                    // Read as a footnote by its label rather than as an unnamed attachment, and pressed as a link to its note.
                    let element = inlineElement(.link, label: "Footnote \(label)", range: place, press: .footnote(label))
                    string.addAttribute(.accessibilityAttachment, value: element, range: range)
                default:
                    break
                }
            }
        }
    }

    /// A leaf's inline texts, each with where it starts in the leaf's display text: a paragraph's or heading's one, or a
    /// table row's cells, joined there by `PlainTextProjection.cellSeparator`.
    nonisolated static func inlineParts(of content: LeafContent) -> [(start: Int, content: InlineContent)] {
        switch content {
        case .inline(let inline):
            return [(0, inline)]
        case .cells(let cells):
            var start = 0
            return cells.map { cell in
                defer { start += cell.length + PlainTextProjection.cellSeparator.utf16.count }
                return (start, cell)
            }
        case .text, .none:
            return []
        }
    }

    /// The element VoiceOver reads a link, image, footnote marker or note's opening at `range` of the text as, the one
    /// made before until the text changes.
    private func inlineElement(
        _ role: NSAccessibility.Role, label: String, range: NSRange, press: InlineAccessibilityElement.Press?
    ) -> InlineAccessibilityElement {
        let key = InlineAccessibilityElement.Key(range: range, role: role)
        if let element = accessibilityReads.elements[key] {
            return element
        }
        let element = InlineAccessibilityElement(role: role, label: label, range: range, press: press, list: self, parent: canvas)
        accessibilityReads.elements[key] = element
        return element
    }

    // MARK: - Actions

    /// What VoiceOver's Actions menu offers at the caret: checking its task item, and its table's row and column
    /// commands.
    func accessibilityActions() -> [NSAccessibilityCustomAction] {
        guard isEditable, let document = engine.document, let caret = engine.caretPosition() ?? engine.selection?.focus,
              caret.index < document.leaves.count else {
            return []
        }
        var actions: [NSAccessibilityCustomAction] = []
        let leaf = document.leaves[caret.index]
        if let depth = leaf.containers.frames.lastIndex(where: { $0.listItem?.task != nil }),
           let checked = leaf.containers.frames[depth].listItem?.task {
            actions.append(NSAccessibilityCustomAction(name: checked ? "Uncheck" : "Check") { [weak self] in
                guard let self, engine.toggleTask(atLeaf: caret.index, depth: depth) else {
                    return false
                }
                // The box isn't in the text, so its change is told, not read: once the Actions menu has closed, as VoiceOver
                // speaks over what's said while it's open.
                DispatchQueue.main.async { [weak self] in
                    self?.announce(checked ? "Unchecked" : "Checked")
                }
                return true
            })
        }
        if BlockListEngine.isTableRow(leaf.kind) {
            for command in TableCommand.allCases where engine.canApplyTableCommand(command) {
                actions.append(NSAccessibilityCustomAction(name: command.title) { [weak self] in
                    self?.engine.applyTableCommand(command)
                    return true
                })
            }
        }
        return actions
    }
}
