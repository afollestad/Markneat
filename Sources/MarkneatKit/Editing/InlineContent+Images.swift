import Foundation

/// Images in a block's content: finding one by its character, and sizing it.
extension InlineContent {
    /// The image whose character is at `offset`.
    public func image(at offset: Int) -> ImageSpec? {
        for span in spans where span.range == offset..<(offset + 1) {
            if case .image(let image) = span.style {
                return image
            }
        }
        return nil
    }

    /// Whether this content is one image and nothing else: a paragraph that shows as an image block.
    public var isLoneImage: Bool {
        length == 1 && image(at: 0) != nil
    }

    /// Whether the image at `offset` can take a size where it's written, in a block of `kind`. Sized, it's written as
    /// an `<img>` tag, and a line holding nothing but such a tag at the start of a paragraph (or of a setext heading)
    /// starts an HTML block, which would take the lines after it as HTML too. That's fine for a paragraph that is the
    /// image alone, unwrapped (`MarkdownDocument.resizeImage` makes it that HTML block, or breaks the tag across lines),
    /// and nowhere else; not even that in a task item, whose box must start a paragraph (`opensTaskItem`).
    public func canResizeImage(at offset: Int, in kind: LeafKind, opensTaskItem: Bool = false) -> Bool {
        guard image(at: offset) != nil else {
            return false
        }
        switch kind {
        case .heading(_, .atx):
            // The `#` comes first on the line.
            return true
        case .paragraph, .heading(_, .setext):
            break
        default:
            return false
        }
        guard startsLineAlone(offset) else {
            return true
        }
        return kind == .paragraph && length == 1 && spans.count == 1 && !opensTaskItem
    }

    /// Whether the image at `offset` would stand alone on the block's first line: first, covered by no other span (a
    /// link or a style writes its own syntax before it), with nothing but spaces after it before the line ends.
    private func startsLineAlone(_ offset: Int) -> Bool {
        let wrapped = spans.contains { span in
            guard span.range.contains(0) else {
                return false
            }
            if case .image = span.style {
                return false
            }
            return true
        }
        guard offset == 0, !wrapped else {
            return false
        }
        let breaks = spans.filter { span in
            switch span.style {
            case .softBreak, .hardBreak:
                true
            default:
                false
            }
        }
        let lineEnd = breaks.map(\.range.lowerBound).filter { $0 >= 1 }.min() ?? length
        return text.utf16.dropFirst(1).prefix(lineEnd - 1).allSatisfy { $0 == 0x20 || $0 == 0x09 }
    }

    /// This content with the image at `offset` sized `width` by `height` points, which saving writes as an `<img>` tag
    /// (the tag it was written as, edited, when it was one); `nil` when no image is there.
    public func resizingImage(at offset: Int, width: Int, height: Int) -> InlineContent? {
        guard let index = spans.firstIndex(where: { span in
            guard span.range == offset..<(offset + 1), case .image = span.style else {
                return false
            }
            return true
        }), case .image(var image) = spans[index].style else {
            return nil
        }
        image.width = max(width, 1)
        image.height = max(height, 1)
        var result = self
        result.spans[index].style = .image(image)
        // The exact source written before (`![a](b)`) no longer says this.
        result.origins = origins.filter { !$0.displayRange.overlaps(offset..<(offset + 1)) }
        return result
    }
}
