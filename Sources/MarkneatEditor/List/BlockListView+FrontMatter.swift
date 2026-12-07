import AppKit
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
        var addsTag = false
        var addsField = false
        /// `BlockListView.frontMatterHoldsValue`.
        var holdsValue = false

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
            guard let fields = document.frontMatterFields() else {
                return 0
            }
            var content = FrontMatterHeaderContent(fields: fields, isEditable: isEditable, theme: theme)
            content.addsTag = isEditable && header.addsTag
            content.addsField = isEditable && header.addsField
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

    /// Frames the header over item 0's hidden view, or hides it while that isn't mounted or shows the YAML.
    func positionFrontMatterHeader() {
        guard let view = mounted[0]?.view, view.rendered?.appearance == .frontMatterHeader else {
            frontMatterHeader?.host.isHidden = true
            return
        }
        let host = frontMatterHeaderSession().host
        if host.frame != view.frame {
            host.frame = view.frame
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
        guard isEditable, let document, let leaf = document.leaves.first, showsFrontMatterHeader(leaf),
              case .text(let text) = document.content(at: 0) else {
            return
        }
        let closer = (text as NSString).range(of: "\n", options: .backwards).location
        placeCaret(at: DocumentPosition(index: 0, offset: closer == NSNotFound ? 0 : closer))
    }

    private func frontMatterHeaderSession() -> FrontMatterHeaderSession {
        if let frontMatterHeader {
            return frontMatterHeader
        }
        let actions = FrontMatterHeaderActions(
            editYAML: { [weak self] in self?.editFrontMatterSource() },
            addTag: { [weak self] in self?.beginAddingFrontMatterTag() },
            addField: { [weak self] in self?.beginAddingFrontMatterField() },
            removeTag: { [weak self] tag in self?.removeFrontMatter(.removeTag(tag), named: "Remove Tag") },
            removeField: { [weak self] id in self?.removeFrontMatter(.removeField(id), named: "Remove Field") },
            inputTookKeyboard: { [weak self] in self?.frontMatterInputTookKeyboard() },
            inputChanged: { [weak self] input, text in self?.frontMatterInputChanged(input, text: text) },
            inputEnded: { [weak self] input, text, end in self?.frontMatterInputEnded(input, text: text, end: end) }
        )
        let host = FrontMatterHeaderHost(actions: actions) { [weak self] in
            self?.fieldsUndoManager
        }
        host.isHidden = true
        canvas.addSubview(host)
        let session = FrontMatterHeaderSession(host: host)
        frontMatterHeader = session
        return session
    }
}
