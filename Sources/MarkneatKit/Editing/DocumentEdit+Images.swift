import Foundation

/// Sizing an image where it's written.
extension MarkdownDocument {
    /// Gives the image on character `offset` of paragraph or heading `index` its new size, which saving writes as an
    /// `<img>` tag. A paragraph that is the image alone becomes an HTML block holding that tag: Markdown reads a line of
    /// nothing but an `<img>` tag as one, and the model has to hold what the file will read back as. Where that block
    /// would loosen a tight list (`htmlBlockLoosensItem`), it stays a paragraph instead, its tag broken across lines
    /// so that no line holds a whole one, and so does one whose tag can't go on one line. Returns whether the image
    /// was there and can be sized where it's written (`InlineContent.canResizeImage`).
    @discardableResult
    public mutating func resizeImage(at offset: Int, inLeaf index: Int, width: Int, height: Int) -> Bool {
        guard leaves.indices.contains(index), case .inline(let content) = content(at: index),
              content.canResizeImage(at: offset, in: leaves[index].kind, opensTaskItem: opensTaskItem(at: index)),
              var resized = content.resizingImage(at: offset, width: width, height: height) else {
            return false
        }
        if leaves[index].kind == .paragraph, resized.isLoneImage, resized.spans.count == 1, var image = resized.image(at: 0) {
            let written = MarkdownSerializer.markdown(of: image)
            let tag = HTMLTag(written)
            let oneLine = tag?.onOneLine ?? written
            if htmlBlockLoosensItem(at: index), let broken = tag?.breakingBeforeLastAttribute {
                image.htmlTag = broken
                resized.spans[0].style = .image(image)
                replaceContent(at: index, with: .inline(resized))
            } else if oneLine.utf8.contains(UInt8(ascii: "\n")) {
                // A value holding a line break (content's lines end in `\n`, whatever the file's do) keeps the tag across
                // lines, where its first holds no whole tag.
                replaceContent(at: index, with: .inline(resized))
            } else {
                // On one line, even if the paragraph wrote it across two: the block starts with a whole tag.
                changeKind(at: index, to: .htmlBlock)
                replaceContent(at: index, with: .text(oneLine))
            }
        } else {
            replaceContent(at: index, with: .inline(resized))
        }
        return true
    }

    /// Whether an HTML block at leaf `index` would loosen a tight list: the leaf after it is more of the same tight item
    /// (a nested list, say), which a block running to a blank line would take in as HTML, so a blank line would have
    /// to go between them (`TriviaPolicy`).
    private func htmlBlockLoosensItem(at index: Int) -> Bool {
        guard index + 1 < leaves.count else {
            return false
        }
        let containers = leaves[index].containers
        let next = leaves[index + 1].containers
        let shared = ContainerPrefixes.sharedDepth(containers, next)
        // The next item of the list starts a line of its own, which ends the block.
        if shared < containers.depth, shared < next.depth, case .listItem = containers.frames[shared], case .listItem = next.frames[shared] {
            return false
        }
        for case .listItem(let item) in containers.frames.prefix(shared).reversed() {
            return item.isTight
        }
        return false
    }

    /// Whether leaf `index` starts a task item: its box goes on its first line.
    public func opensTaskItem(at index: Int) -> Bool {
        leaves.indices.contains(index) && itemOpened(at: index)?.task != nil
    }

    /// Gives image `number` (counting from 0) of those HTML block `index` shows rendered (`HTMLDisplay`) a new size, in
    /// the tag that wrote it. `source` is the image the person resized, which must be the one found there. Returns
    /// whether it was.
    @discardableResult
    public mutating func resizeImage(number: Int, source: String, inHTMLBlockAt index: Int, width: Int, height: Int) -> Bool {
        guard leaves.indices.contains(index), leaves[index].kind == .htmlBlock, case .text(let html) = content(at: index),
              let display = HTMLDisplay(html: html), display.imageTags.indices.contains(number) else {
            return false
        }
        let tags = HTMLTokenizer.tags(html)
        let written = display.imageTags[number]
        guard tags.indices.contains(written), tags[written].tag.name == "img", tags[written].tag.value(of: "src") == source else {
            return false
        }
        var tag = tags[written].tag
        tag.setAttribute("width", to: String(max(width, 1)))
        tag.setAttribute("height", to: String(max(height, 1)))
        replaceContent(at: index, with: .text(html.replacingCharacters(in: tags[written].range, with: tag.source)))
        return true
    }
}
