import MarkneatKit

/// Front matter `FrontMatterFields` reads shows as a header (`FrontMatterHeaderHosting`) rather than its YAML: leaf 0's
/// view is hidden (`BlockAppearance.frontMatterHeader`), its slot takes the header's height, and the header is drawn over
/// it from a host on the canvas, so it scrolls and clips with the text. Edit YAML, or find, shows the YAML in its place as
/// a rendered block's source (`BlockListEngine+RenderedBlocks.swift`) until the keyboard goes to another block.
extension BlockListEngine {
    package final class FrontMatterHeaderSession {
        package let host: any FrontMatterHeaderHosting
        /// The block and generation whose front matter the host shows, until an edit to the block (`forget`).
        package var shown: (block: BlockID, generation: Int)?
        /// The fields the host shows, which its rows' IDs name (`commitFrontMatter`).
        package var fields: FrontMatterFields?
        package var measured: (width: CGFloat, height: CGFloat)?
        /// Whether the new tag's pill, or the new field's row, shows (`beginAddingFrontMatterTag`).
        package var addsTag = false {
            didSet { newTag = "" }
        }
        /// The workspace's tags, most used first, as the new tag's input opened (`EditorController.workspaceTags`).
        package var tagCatalog: [String] = []
        package var addsField = false
        /// What's typed in the new tag's input, which its width follows (`FrontMatterHeaderContent.newTagWidth`).
        package var newTag = ""
        /// The input being edited and the size its text asked for as the header was last measured with it
        /// (`fitFrontMatterInput`).
        package var inputFit: (input: FrontMatterInput, size: CGSize)?
        /// Bumped to have the header measured again: shown, a new count makes the header's content differ.
        package var inputResizes = 0
        /// `BlockListEngine.frontMatterHoldsValue`.
        package var holdsValue = false
        /// The caret a command that opened an input came from, to go back to as the header lets the keyboard go.
        package var returnTo: FrontMatterReturnPlace?
        /// Item 0's gap, in em, while the header shows with no front matter yet (`syncPendingFrontMatterGap`).
        package var pendingGap: Double?

        /// The catalog's tags that `tags` lacks and that hold what's typed, those starting with it first.
        package func suggestedTags(excluding tags: [String]) -> [String] {
            let typed = newTag.trimmingCharacters(in: .whitespaces)
            let taken = Set(tags.map(FrontMatterFields.tagKey))
            var starting: [String] = []
            var containing: [String] = []
            for tag in tagCatalog where !taken.contains(FrontMatterFields.tagKey(tag)) {
                if typed.isEmpty || tag.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil {
                    starting.append(tag)
                    if starting.count == Self.suggestionLimit {
                        break
                    }
                } else if tag.localizedStandardContains(typed) {
                    containing.append(tag)
                }
            }
            return Array((starting + containing).prefix(Self.suggestionLimit))
        }

        private static let suggestionLimit = 6

        /// Whether an input is open in a header with no front matter behind it yet: nothing's written until it commits.
        package func isPending(in document: MarkdownDocument) -> Bool {
            (addsTag || addsField) && document.leaves.first.map { $0.kind != .frontMatter } == true
        }

        package init(host: any FrontMatterHeaderHosting) {
            self.host = host
        }
    }

    /// The header's height `width` points wide, measured on the main actor only (prefetch skips it), and again only when
    /// what it shows or the width changes.
    package func frontMatterHeaderHeight(width: CGFloat) -> CGFloat {
        guard let document, let leaf = document.leaves.first else {
            return 0
        }
        let header = frontMatterHeaderSession()
        if header.shown?.block != leaf.id || header.shown?.generation != generation {
            let pending = header.isPending(in: document)
            let fields = pending ? nil : document.frontMatterFields()
            guard pending || fields != nil else {
                return 0
            }
            var content = fields.map { FrontMatterHeaderContent(fields: $0, isEditable: isEditable, theme: theme) }
                ?? FrontMatterHeaderContent(pendingWithTheme: theme)
            content.addsTag = isEditable && header.addsTag
            if content.addsTag {
                content.newTagWidth = theme.frontMatterNewTagWidth(for: header.newTag)
                content.tagSuggestions = header.suggestedTags(excluding: content.tags)
            }
            content.addsField = isEditable && header.addsField
            content.inputResizes = header.inputResizes
            if header.host.show(content) {
                header.measured = nil
            }
            header.shown = (leaf.id, generation)
            header.fields = fields
        }
        if let measured = header.measured, abs(measured.width - width) <= 0.25 {
            return measured.height
        }
        counters.frontMatterMeasures += 1
        // Never 0: the index takes a block of no height for one with no lines (`BlockHeightIndex.setMeasured`).
        let height = max(header.host.height(fittingWidth: width), 1)
        header.measured = (width, height)
        return height
    }

    /// Leaf `block` changed: the header reads it again as it's next shown.
    package func forgetFrontMatterHeader(ifShowing block: BlockID) {
        if frontMatterHeader?.shown?.block == block {
            frontMatterHeader?.shown = nil
        }
    }

    /// Frames the header over item 0's hidden view, or in its gap while there's no front matter yet, or hides it while
    /// that isn't mounted or shows the YAML.
    package func positionFrontMatterHeader(_ geometry: ColumnGeometry) {
        let frame: CGRect
        if let header = frontMatterHeader, header.pendingGap != nil, let measured = header.measured {
            frame = CGRect(x: geometry.leading, y: geometry.top, width: geometry.width, height: measured.height)
        } else if let view = mounted[0]?.view, view.rendered?.appearance == .frontMatterHeader {
            frame = view.frameInList
        } else {
            frontMatterHeader?.host.isHidden = true
            return
        }
        let header = frontMatterHeaderSession().host
        if header.frame != frame {
            header.frame = frame
        }
        if header.isHidden {
            header.isHidden = false
        }
    }

    /// `position`, unless it's at either end of the front matter while the header shows (the document's start, or source
    /// mode's blank line below it): then the start of the block after the header, as neither asks for the YAML. Where no
    /// block after the header takes the caret, its YAML does.
    package func caretPastFrontMatterHeader(_ position: DocumentPosition) -> DocumentPosition {
        guard position.index == 0, position.offset == 0 || position.offset >= length(ofLeaf: 0), let leaf = document?.leaves.first,
              showsFrontMatterHeader(leaf), let next = caretLeaf(from: 0, step: 1) else {
            return position
        }
        return DocumentPosition(index: next, offset: 0)
    }

    /// Edit YAML: the caret goes to the end of the last field, the YAML showing in the header's place.
    package func editFrontMatterSource() {
        host.commitMarkedText()
        finishFrontMatterEditing(discarding: false)
        guard isEditable, let document, let leaf = document.leaves.first, showsFrontMatterHeader(leaf) else {
            return
        }
        placeCaretAtFrontMatterEnd()
    }

    /// The header shows in place of its YAML, the keyboard staying at it (`keyboardAtFrontMatterHeader`). Returns whether
    /// the YAML showed and can show as the header.
    package func concealFrontMatterSource() -> Bool {
        guard let leaf = document?.leaves.first, leaf.kind == .frontMatter, leaf.id == revealedBlock,
              rendersConcealed(leaf) else {
            return false
        }
        // First, as the YAML's view hides with the keyboard in it.
        host.giveKeyboardToCanvas()
        concealSource(unlessShowing: nil)
        let start = DocumentPosition(index: 0, offset: 0)
        selection = DocumentSelection(anchor: start, focus: start)
        // Taller, the YAML may have been scrolled past its top, where the header would now sit out of view.
        reveal(0)
        return true
    }

    /// The canvas has the keyboard at the header, with nothing selected: the header holds no caret of its own.
    package var keyboardAtFrontMatterHeader: Bool {
        selection.map { $0.isEmpty && showsFrontMatterHeader(at: $0.focus.index) } ?? false
    }

    /// Where the caret goes on from the keyboard at the header, as ↓ takes it: the block below, or nil where none takes it.
    package func caretBelowFrontMatterHeader() -> DocumentPosition? {
        guard keyboardAtFrontMatterHeader, let focus = selection?.focus else {
            return nil
        }
        let below = caretPastFrontMatterHeader(focus)
        return below.index > 0 ? below : nil
    }

    /// ↓ or → from the keyboard at the header, while it shows: the caret goes into the block below it. Returns whether it
    /// did; scrolled away from, the keys scroll as they would anyway.
    package func moveCaretBelowFrontMatterHeader(for command: EditorCommand) -> Bool {
        guard isEditable, [.moveDown, .moveRight, .moveForward].contains(command), let header = frontMatterHeader?.host, !header.isHidden,
              host.viewport.intersects(header.frame), let below = caretBelowFrontMatterHeader() else {
            return false
        }
        restoreCaret(at: below)
        // Past a header taller than the view, the caret would land out of sight.
        reveal(index.firstItem(ofLeaf: below.index))
        return true
    }

    package func placeCaretAtFrontMatterEnd() {
        if let end = frontMatterEnd() {
            placeCaret(at: end)
        }
    }

    /// The end of the front matter's last line before its closing fence.
    package func frontMatterEnd() -> DocumentPosition? {
        guard let document, document.leaves.first?.kind == .frontMatter, case .text(let text) = document.content(at: 0) else {
            return nil
        }
        let closer = (text as NSString).range(of: "\n", options: .backwards).location
        return DocumentPosition(index: 0, offset: closer == NSNotFound ? 0 : closer)
    }

    package func frontMatterHeaderSession() -> FrontMatterHeaderSession {
        if let frontMatterHeader {
            return frontMatterHeader
        }
        var actions = FrontMatterHeaderActions()
        actions.editYAML = { [weak self] in self?.editFrontMatterSource() }
        actions.addTag = { [weak self] in self?.beginAddingFrontMatterTag() }
        actions.pickTag = { [weak self] tag in self?.pickFrontMatterTag(tag) }
        actions.addField = { [weak self] in self?.beginAddingFrontMatterField() }
        actions.discardField = { [weak self] in self?.discardNewFrontMatterField() }
        actions.removeTag = { [weak self] tag in self?.removeFrontMatter(.removeTag(tag), named: "Remove Tag") }
        actions.removeField = { [weak self] id in self?.removeFrontMatter(.removeField(id), named: "Remove Property") }
        actions.inputTookKeyboard = { [weak self] in self?.frontMatterInputTookKeyboard() }
        actions.inputChanged = { [weak self] input, text in self?.frontMatterInputChanged(input, text: text) }
        actions.inputSelected = { [weak self] in self?.fitFrontMatterInputSoon() }
        actions.inputEnded = { [weak self] input, text, end in self?.frontMatterInputEnded(input, text: text, end: end) }
        let session = FrontMatterHeaderSession(host: host.makeFrontMatterHeader(actions: actions))
        frontMatterHeader = session
        return session
    }
}

/// Where the keyboard goes back to as the front matter header lets it go (`BlockListEngine.frontMatterReturnPosition()`).
package struct FrontMatterReturnPlace {
    package let caret: DocumentPosition
    package let block: BlockID
    /// The block's length then: changed since, an offset in it names another place.
    package let length: Int
}
