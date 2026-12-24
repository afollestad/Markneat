import MarkneatKit

/// Text dropped into a block, one undo step each, selected where it lands: the note's own with its styles, links, and
/// images, code's staying literal, and any other as Paste and Match Style types it.
extension BlockListEngine {
    /// The step's name, as a text view names its own drops'.
    private static let dropName = "Drag"

    /// The place `location` of what `view`, a mounted block's, shows.
    package func position(at location: Int, in view: any BlockTextHosting) -> DocumentPosition? {
        item(of: view).map { item in
            DocumentPosition(index: index.leaf(ofItem: item), offset: modelOffset(location, in: view))
        }
    }

    /// Moves what's selected in the block with the keyboard to `place`, or copies it there; `text` is the selection as
    /// plain text, for a block that holds no styles. Returns whether it did: a move to where the text already is doesn't.
    package func dropSelection(as text: String, at place: DocumentPosition, moving: Bool) -> Bool {
        guard isEditable, selection == nil, let source = selectedRange(), source.start < source.end, holdsCaret(place.index),
              !moving || place < source.start || source.end < place, let dropped = copiedContent() else {
            return false
        }
        let first = min(source.start.index, place.index)
        let last = max(source.start.index, place.index)
        var start = place
        var end = place
        let committed = commitStructural(touching: first, named: Self.dropName, span: first..<(last + 1)) { document in
            reconcile([first, last], in: &document)
            // The later place first, so the earlier one's offsets still count.
            if moving, place < source.start {
                document.delete(from: source.start, to: source.end)
            }
            end = Self.insert(dropped, as: text, at: place, in: &document)
            if moving, source.end < place {
                let length = document.content(at: source.start.index).length
                document.delete(from: source.start, to: source.end)
                if source.start.index == place.index {
                    // A row keeps the breaks between the cells it's taken from.
                    let moved = length - document.content(at: source.start.index).length
                    start.offset -= moved
                    end.offset -= moved
                }
            }
        }
        if committed {
            collapseBlockSelections()
            select(from: start, to: end, backward: false)
        }
        return committed
    }

    /// Puts `text` from outside the note in at `place`; or the image `html` is, when it's nothing else, which some browsers
    /// drag as its HTML beside its address. Returns whether it went in.
    package func dropText(_ text: String, html: String?, at place: DocumentPosition) -> Bool {
        guard isEditable, !text.isEmpty, holdsCaret(place.index) else {
            return false
        }
        // First, as a front matter value being typed lands as the keyboard leaves it, a step of its own.
        placeCaret(at: place)
        guard let before = document else {
            return false
        }
        let kind = before.leaves[place.index].kind
        let image = html.flatMap(HTMLImporter.fragment).flatMap { $0.isImage ? $0 : nil }
        // Not part of the typing around it.
        history.breakTypingRun()
        history.asOneStep(named: Self.dropName) {
            if Self.holdsCells(kind) {
                pasteIntoCell((place, place), named: Self.dropName) { document in
                    image.map { document.cellPaste($0, inRowAt: place.index, from: place.offset, to: place.offset) } ?? Self.cellContent(of: text)
                }
            } else if let image, Self.isInline(kind) {
                pasteFragment(image, named: Self.dropName, over: (place, place))
            } else {
                typePasted(text)
            }
        }
        history.breakTypingRun()
        guard let document, !document.leaves.isIdentical(to: before.leaves) else {
            return false
        }
        collapseBlockSelections()
        if let end = caretPosition(), place < end {
            select(from: place, to: end, backward: false)
        }
        return true
    }

    /// Puts `dropped` in at `place`, or `text`, what it says, where the block holds plain text. Returns where it ends.
    private static func insert(
        _ dropped: Copied, as text: String, at place: DocumentPosition, in document: inout MarkdownDocument
    ) -> DocumentPosition {
        let (index, offset) = (place.index, place.offset)
        let kind = document.leaves[index].kind
        if holdsCells(kind) {
            let content = switch dropped {
            case .fragment(let fragment): document.cellPaste(fragment, inRowAt: index, from: offset, to: offset)
            case .text(let text): cellContent(of: text)
            }
            return document.replaceInRow(from: offset, to: offset, at: index, with: content)
        }
        guard isInline(kind) else {
            document.replaceText(in: offset..<offset, ofLeaf: index, with: text)
            return DocumentPosition(index: index, offset: offset + text.utf16.count)
        }
        return switch dropped {
        case .fragment(let fragment): document.paste(fragment, at: place)
        case .text(let text): document.paste(literal(text), at: place)
        }
    }

    /// `text` with nothing in it read as Markdown, for code dropped into a paragraph.
    private static func literal(_ text: String) -> DocumentFragment {
        var document = MarkdownParser.parse(SourceBuffer("text\n"))
        document.replaceContent(at: 0, with: .inline(InlineContent(plain: withoutLineEnding(text))))
        return document.fragment(blocks: 0..<1)
    }
}

private extension DocumentFragment {
    /// Whether it's one image and nothing else.
    var isImage: Bool {
        guard document.leaves.count == 1, case .inline(let content) = document.content(at: 0) else {
            return false
        }
        return content.length == 1 && content.image(at: 0) != nil
    }
}
