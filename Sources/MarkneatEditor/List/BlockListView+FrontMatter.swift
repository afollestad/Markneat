import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Front matter `FrontMatterFields` reads shows as a header (`FrontMatter/`) rather than its YAML: leaf 0's view is
/// hidden (`BlockAppearance.frontMatterHeader`), its slot takes the header's height, and the header is drawn over it
/// from a host on the canvas, so it scrolls and clips with the text. Edit YAML, or find, shows the YAML in its place as a
/// rendered block's source (`BlockListView+RenderedBlocks.swift`) until the keyboard goes to another block.
extension BlockListView {
    final class FrontMatterHeaderSession {
        let host: FrontMatterHeaderHost
        /// The block and generation whose front matter the host shows, until an edit to the block (`forget`).
        var shown: (block: BlockID, generation: Int)?
        /// The fields the host shows, which its rows' IDs name (`commitFrontMatter`).
        var fields: FrontMatterFields?
        var measured: (width: CGFloat, height: CGFloat)?
        /// Whether the new tag's pill, or the new field's row, shows (`beginAddingFrontMatterTag`).
        var addsTag = false {
            didSet { newTag = "" }
        }
        var addsField = false
        /// What's typed in the new tag's input, which its width follows (`FrontMatterHeaderContent.newTagWidth`).
        var newTag = ""
        /// The input being edited and the size its text asked for as the header was last measured with it
        /// (`fitFrontMatterInput`).
        var inputFit: (input: FrontMatterInput, size: CGSize)?
        /// Bumped to have the header measured again: shown, a new count makes the header's content differ.
        var inputResizes = 0
        /// `BlockListView.frontMatterHoldsValue`.
        var holdsValue = false
        /// The caret a command that opened an input came from, to go back to as the header lets the keyboard go.
        var returnTo: FrontMatterReturnPlace?
        /// Item 0's gap, in em, while the header shows with no front matter yet (`syncPendingFrontMatterGap`).
        var pendingGap: Double?

        /// Whether an input is open in a header with no front matter behind it yet: nothing's written until it commits.
        func isPending(in document: MarkdownDocument) -> Bool {
            (addsTag || addsField) && document.leaves.first.map { $0.kind != .frontMatter } == true
        }

        init(host: FrontMatterHeaderHost) {
            self.host = host
        }
    }

    func showsFrontMatterHeader(_ leaf: Leaf) -> Bool {
        leaf.kind == .frontMatter && showsRendered(leaf)
    }

    func showsFrontMatterHeader(at leafIndex: Int) -> Bool {
        document.map { $0.leaves.indices.contains(leafIndex) && showsFrontMatterHeader($0.leaves[leafIndex]) } ?? false
    }

    /// The header's height `width` points wide, measured on the main actor only (prefetch skips it), and again only when
    /// what it shows or the width changes.
    func frontMatterHeaderHeight(width: CGFloat) -> CGFloat {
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
                content.newTagWidth = FrontMatterHeader.newTagWidth(for: header.newTag, theme: theme)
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
    func forgetFrontMatterHeader(ifShowing block: BlockID) {
        if frontMatterHeader?.shown?.block == block {
            frontMatterHeader?.shown = nil
        }
    }

    /// Frames the header over item 0's hidden view, or in its gap while there's no front matter yet, or hides it while
    /// that isn't mounted or shows the YAML.
    func positionFrontMatterHeader(_ geometry: ColumnGeometry) {
        let frame: NSRect
        if let header = frontMatterHeader, header.pendingGap != nil, let measured = header.measured {
            frame = NSRect(x: geometry.leading, y: geometry.top, width: geometry.width, height: measured.height)
        } else if let view = mounted[0]?.view, view.rendered?.appearance == .frontMatterHeader {
            frame = view.frame
        } else {
            frontMatterHeader?.host.isHidden = true
            return
        }
        let host = frontMatterHeaderSession().host
        if host.frame != frame {
            host.frame = frame
        }
        if host.isHidden {
            host.isHidden = false
        }
    }

    /// `position`, unless it's at either end of the front matter while the header shows (the document's start, or source
    /// mode's blank line below it): then the start of the block after the header, as neither asks for the YAML. Where
    /// nothing follows the header but a block too large to show, its YAML takes the caret.
    func caretPastFrontMatterHeader(_ position: DocumentPosition) -> DocumentPosition {
        guard position.index == 0, position.offset == 0 || position.offset >= length(ofLeaf: 0), let leaf = document?.leaves.first,
              showsFrontMatterHeader(leaf), let next = caretLeaf(from: 0, step: 1, crossingHuge: false) else {
            return position
        }
        return DocumentPosition(index: next, offset: 0)
    }

    /// Edit YAML: the caret goes to the end of the last field, the YAML showing in the header's place.
    func editFrontMatterSource() {
        commitMarkedText()
        finishFrontMatterEditing(discarding: false)
        guard isEditable, let document, let leaf = document.leaves.first, showsFrontMatterHeader(leaf) else {
            return
        }
        placeCaretAtFrontMatterEnd()
    }

    /// The header shows in place of its YAML, the keyboard staying at it (`keyboardAtFrontMatterHeader`). Returns whether
    /// the YAML showed and can show as the header.
    func concealFrontMatterSource() -> Bool {
        guard let leaf = document?.leaves.first, leaf.kind == .frontMatter, leaf.id == revealedBlock, rendersConcealed(leaf) else {
            return false
        }
        // First, as the YAML's view hides with the keyboard in it.
        window?.makeFirstResponder(canvas)
        concealSource(unlessShowing: nil)
        let start = DocumentPosition(index: 0, offset: 0)
        selection = DocumentSelection(anchor: start, focus: start)
        // Taller, the YAML may have been scrolled past its top, where the header would now sit out of view.
        reveal(0)
        return true
    }

    /// The canvas has the keyboard at the header, with nothing selected: the header holds no caret of its own.
    var keyboardAtFrontMatterHeader: Bool {
        selection.map { $0.isEmpty && showsFrontMatterHeader(at: $0.focus.index) } ?? false
    }

    /// Where the caret goes on from the keyboard at the header, as ↓ takes it: the block below, or nil where none takes it.
    func caretBelowFrontMatterHeader() -> DocumentPosition? {
        guard keyboardAtFrontMatterHeader, let focus = selection?.focus else {
            return nil
        }
        let below = caretPastFrontMatterHeader(focus)
        return below.index > 0 ? below : nil
    }

    /// ↓ or → from the keyboard at the header, while it shows: the caret goes into the block below it. Returns whether it
    /// did; scrolled away from, the keys scroll as they would anyway.
    func moveCaretBelowFrontMatterHeader(for selector: Selector) -> Bool {
        let onward = [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:))]
        guard isEditable, onward.contains(selector), let host = frontMatterHeader?.host, !host.isHidden,
              contentView.bounds.intersects(host.frame), let below = caretBelowFrontMatterHeader() else {
            return false
        }
        restoreCaret(at: below)
        // Past a header taller than the view, the caret would land out of sight.
        reveal(index.firstItem(ofLeaf: below.index))
        return true
    }

    func placeCaretAtFrontMatterEnd() {
        if let end = frontMatterEnd() {
            placeCaret(at: end)
        }
    }

    /// The end of the front matter's last line before its closing fence.
    func frontMatterEnd() -> DocumentPosition? {
        guard let document, document.leaves.first?.kind == .frontMatter, case .text(let text) = document.content(at: 0) else {
            return nil
        }
        let closer = (text as NSString).range(of: "\n", options: .backwards).location
        return DocumentPosition(index: 0, offset: closer == NSNotFound ? 0 : closer)
    }

    func frontMatterHeaderSession() -> FrontMatterHeaderSession {
        if let frontMatterHeader {
            return frontMatterHeader
        }
        let actions = FrontMatterHeaderActions(
            editYAML: { [weak self] in self?.editFrontMatterSource() },
            addTag: { [weak self] in self?.beginAddingFrontMatterTag() },
            addField: { [weak self] in self?.beginAddingFrontMatterField() },
            discardField: { [weak self] in self?.discardNewFrontMatterField() },
            removeTag: { [weak self] tag in self?.removeFrontMatter(.removeTag(tag), named: "Remove Tag") },
            removeField: { [weak self] id in self?.removeFrontMatter(.removeField(id), named: "Remove Field") },
            inputTookKeyboard: { [weak self] in self?.frontMatterInputTookKeyboard() },
            inputChanged: { [weak self] input, text in self?.frontMatterInputChanged(input, text: text) },
            inputSelected: { [weak self] in self?.fitFrontMatterInputSoon() },
            inputEnded: { [weak self] input, text, end in self?.frontMatterInputEnded(input, text: text, end: end) }
        )
        let host = FrontMatterHeaderHost(actions: actions, canvas: canvas) { [weak self] in
            self?.fieldsUndoManager
        }
        host.isHidden = true
        canvas.addSubview(host)
        let session = FrontMatterHeaderSession(host: host)
        frontMatterHeader = session
        return session
    }
}

/// Where the keyboard goes back to as the front matter header lets it go (`BlockListView.frontMatterReturnPosition()`).
struct FrontMatterReturnPlace {
    let caret: DocumentPosition
    let block: BlockID
    /// The block's length then: changed since, an offset in it names another place.
    let length: Int
}
