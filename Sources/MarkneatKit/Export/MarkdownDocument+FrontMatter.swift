import Foundation

extension MarkdownDocument {
    /// The document as print and PDF show it: without its front matter, metadata for other tools that no Markdown
    /// renderer shows (`HTMLRenderer` skips it too). Only the first leaf is front matter to Markdown, so the block after
    /// it starts the page with no gap above; a ⌘D copy below it, which Markdown reads as a divider and text, stays.
    public func removingFrontMatter() -> MarkdownDocument {
        guard leaves.first?.kind == .frontMatter else {
            return self
        }
        var document = self
        document.delete(0..<1)
        return document
    }
}
