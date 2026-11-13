import Foundation

/// An HTML block as the editor shows it rendered: the blocks its elements stand for, as `HTMLImporter` reads pasted HTML
/// (headings, paragraphs, lists, quotes, and code, with their inline styles, links, and images), each aligned as the
/// `align` attribute or `text-align` style around it says. A `<picture>` shows its `<img>`.
///
/// Only HTML written entirely in tags the rendered view shows reads as one. Anything else (a comment, a `<table>`, a
/// `<script>`, a tag it doesn't know) leaves the block showing its source, so nothing in it goes unseen.
public struct HTMLDisplay: Sendable {
    public enum Alignment: Sendable, Hashable {
        case natural
        case left
        case center
        case right

        /// The alignment an `align` attribute or `text-align` value names, or `nil` for one this view doesn't show.
        init?(value: String) {
            switch value.trimmingCharacters(in: .whitespaces).lowercased() {
            case "left", "start":
                self = .left
            case "center", "middle":
                self = .center
            case "right", "end":
                self = .right
            default:
                return nil
            }
        }
    }

    /// The blocks, one leaf each, with the containers (quotes, list items) their elements make.
    public let document: MarkdownDocument
    /// Each of `document`'s leaves' alignment.
    public let alignments: [Alignment]

    /// The tags whose meaning the rendered view shows.
    static let renderedTags: Set<String> = [
        "p", "div", "br", "a", "strong", "b", "em", "i", "u", "ins", "s", "strike", "del", "code", "kbd", "pre",
        "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "ul", "ol", "li", "img", "picture", "source"
    ]

    /// Elements whose content a browser never shows, which `HTMLTokenizer` drops: a block holding one shows as source.
    private static let hiddenOpeners = ["<script", "<style", "<template", "<noscript", "<title"]

    /// `html` rendered, or `nil` when it holds anything the rendered view wouldn't show, or nothing at all.
    public init?(html: String) {
        // Comments, declarations, and processing instructions never show.
        guard !html.contains("<!"), !html.contains("<?") else {
            return nil
        }
        let lowered = html.lowercased()
        guard !Self.hiddenOpeners.contains(where: lowered.contains) else {
            return nil
        }
        var builder = HTMLBlockBuilder()
        var sawTag = false
        for token in HTMLTokenizer.tokens(html) {
            switch token {
            case .text(let text):
                builder.text(text)
            case .tag(let tag):
                guard Self.renderedTags.contains(tag.name) else {
                    return nil
                }
                sawTag = true
                if tag.isClosing {
                    builder.close(tag.name)
                } else {
                    builder.open(tag)
                }
            }
        }
        builder.closeAll()
        guard sawTag, !builder.document.leaves.isEmpty, builder.alignments.count == builder.document.leaves.count else {
            return nil
        }
        document = builder.document
        alignments = builder.alignments
    }
}

extension HTMLBlockBuilder {
    /// A block element's `align` attribute or `text-align` style, which the blocks inside it take until it closes. An
    /// inline element's says nothing (browsers copy every run with its computed `text-align`), and a void one never
    /// closes to put the alignment before it back.
    mutating func alignmentEffects(of tag: HTMLTag, declarations: [String: String]) -> [Effect] {
        guard Self.isBlockLevel(tag.name), !tag.isSelfClosing,
              let value = declarations["text-align"] ?? tag.value(of: "align"), let aligned = HTMLDisplay.Alignment(value: value) else {
            return []
        }
        defer { alignment = aligned }
        return [.alignment(previous: alignment)]
    }
}
