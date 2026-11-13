import Foundation

/// Sizing an image where it's written.
extension MarkdownDocument {
    /// Gives the image on character `offset` of paragraph or heading `index` its new size, which saving writes as an
    /// `<img>` tag. A paragraph that is the image alone becomes an HTML block holding that tag: Markdown reads a line of
    /// nothing but an `<img>` tag as one, and the model has to hold what the file will read back as. Returns whether the
    /// image was there and can be sized where it's written (`InlineContent.canResizeImage`).
    @discardableResult
    public mutating func resizeImage(at offset: Int, inLeaf index: Int, width: Int, height: Int) -> Bool {
        guard leaves.indices.contains(index), case .inline(let content) = content(at: index),
              content.canResizeImage(at: offset, in: leaves[index].kind, opensTaskItem: opensTaskItem(at: index)),
              let resized = content.resizingImage(at: offset, width: width, height: height) else {
            return false
        }
        if leaves[index].kind == .paragraph, resized.isLoneImage, resized.spans.count == 1, let image = resized.image(at: 0) {
            changeKind(at: index, to: .htmlBlock)
            replaceContent(at: index, with: .text(MarkdownSerializer.markdown(of: image)))
        } else {
            replaceContent(at: index, with: .inline(resized))
        }
        return true
    }

    /// Whether leaf `index` starts a task item: its box goes on its first line.
    public func opensTaskItem(at index: Int) -> Bool {
        leaves.indices.contains(index) && itemOpened(at: index)?.task != nil
    }

    /// Gives image `number` (counting from 0) of those HTML block `index` shows a new size, in its own tag. `source` is
    /// the image the person resized, which must be the one found there. Returns whether it was.
    @discardableResult
    public mutating func resizeImage(number: Int, source: String, inHTMLBlockAt index: Int, width: Int, height: Int) -> Bool {
        guard leaves.indices.contains(index), leaves[index].kind == .htmlBlock, case .text(let html) = content(at: index) else {
            return false
        }
        let images = HTMLTokenizer.imageTags(html)
        guard images.indices.contains(number), images[number].tag.value(of: "src") == source else {
            return false
        }
        var tag = images[number].tag
        tag.setAttribute("width", to: String(max(width, 1)))
        tag.setAttribute("height", to: String(max(height, 1)))
        replaceContent(at: index, with: .text(html.replacingCharacters(in: images[number].range, with: tag.source)))
        return true
    }
}
