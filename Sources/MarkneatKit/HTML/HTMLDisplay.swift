import Foundation

/// An HTML block as the editor shows it rendered: the blocks its elements stand for, as `HTMLImporter` reads pasted HTML
/// (headings, paragraphs, lists, quotes, and code, with their inline styles, links, and images), each aligned as the
/// `align` attribute or `text-align` style around it says, on the side its `dir` gives `start` and `end`, and running
/// the way that `dir` says. A `<picture>` shows its `<img>`.
///
/// Only HTML written entirely in tags the rendered view shows reads as one. Anything else (a comment, a `<table>`, a
/// `<script>`, a tag it doesn't know) leaves the block showing its source, so nothing in it goes unseen.
public struct HTMLDisplay: Sendable {
    public enum Alignment: Sendable, Hashable {
        case natural
        case left
        case center
        case right
    }

    /// Which way a block's text runs.
    public enum Direction: Sendable, Hashable {
        /// As nothing says: the way its first letter's script runs, as the editor's other blocks do.
        case natural
        case leftToRight
        case rightToLeft
    }

    /// The blocks, one leaf each, with the containers (quotes, list items) their elements make.
    public let document: MarkdownDocument
    /// Each of `document`'s leaves' alignment.
    public let alignments: [Alignment]
    /// Each of `document`'s leaves' direction, as `dir` or `direction` says.
    public let directions: [Direction]
    /// The tag that wrote each image `document` shows, in order, as its number among the HTML's tags
    /// (`HTMLTokenizer.tags(_:)`): resizing an image sizes the tag of the one shown, past those the view leaves out
    /// before it (in `<pre>`, in an element `white-space: pre` makes code, past the depth it reads to).
    let imageTags: [Int]

    /// The tags whose meaning the rendered view shows.
    static let renderedTags: Set<String> = [
        "p", "div", "br", "a", "strong", "b", "em", "i", "u", "ins", "s", "strike", "del", "code", "kbd", "pre",
        "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "ul", "ol", "li", "img", "picture", "source"
    ]

    /// Elements whose content a browser never shows, which `HTMLTokenizer` drops: a block holding one shows as source.
    private static let hiddenOpeners = ["<script", "<style", "<template", "<noscript", "<title"]

    /// `html` rendered, or `nil` when it holds anything the rendered view wouldn't show, or nothing at all.
    public init?(html: String) {
        // Nor do comments, declarations, and processing instructions. Literally, as the tokenizer finds them: a joiner or
        // mark beside one makes another `Character` of it.
        let lowered = html.lowercased()
        guard !(["<!", "<?"] + Self.hiddenOpeners).contains(where: { lowered.range(of: $0, options: .literal) != nil }) else {
            return nil
        }
        var builder = HTMLBlockBuilder()
        var sawTag = false
        var tags = 0
        var imageTags: [Int] = []
        for token in HTMLTokenizer.tokens(html) {
            switch token {
            case .text(let text):
                builder.text(text)
            case .tag(let tag):
                guard Self.renderedTags.contains(tag.name) else {
                    return nil
                }
                sawTag = true
                let taken = builder.imagesTaken
                if tag.isClosing {
                    builder.close(tag.name)
                } else {
                    builder.open(tag)
                }
                if builder.imagesTaken > taken {
                    imageTags.append(tags)
                }
                tags += 1
            }
        }
        builder.closeAll()
        guard sawTag, !builder.document.leaves.isEmpty, builder.alignments.count == builder.document.leaves.count,
              builder.directions.count == builder.alignments.count else {
            return nil
        }
        document = builder.document
        alignments = builder.alignments
        directions = builder.directions
        self.imageTags = imageTags
    }
}

extension HTMLDisplay {
    /// Whether `text` reads right to left, as `dir="auto"` decides: by its first letter (Hebrew's and Arabic's among the
    /// right-to-left ones) or direction mark, past digits, which have none of their own (Arabic-Indic too).
    static func readsRightToLeft(_ text: String) -> Bool {
        firstLetterReadsRightToLeft(text) ?? false
    }

    /// As `readsRightToLeft`, `nil` when no letter or mark decides it.
    static func firstLetterReadsRightToLeft(_ text: String) -> Bool? {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x200F, 0x061C:
                return true
            case 0x200E:
                return false
            default:
                if scalar.properties.isAlphabetic {
                    return rightToLeftScalars.contains { $0.contains(scalar.value) }
                }
            }
        }
        return nil
    }

    /// Hebrew through Arabic Extended-A, their presentation forms, and the right-to-left scripts past the BMP.
    private static let rightToLeftScalars: [ClosedRange<UInt32>] = [
        0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC, 0x10800...0x10FFF, 0x1E800...0x1EFFF
    ]
}

/// A `text-align` value or `align` attribute as written: `start` and `end` take a side only once the direction of the
/// block they align is known (`HTMLBlockBuilder.layoutOfNextBlock`), as `natural`, nothing said, takes `start`'s.
enum WrittenAlignment: Sendable, Hashable {
    case natural, left, center, right, start, end

    /// What `value` names, past `!important` and a browser's own prefix (`-webkit-center`, which a copied `<center>`
    /// carries), or `nil` for one this view doesn't show.
    init?(value: String) {
        var value = Self.declared(value)
        for prefix in ["-webkit-", "-moz-"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        switch value {
        case "left": self = .left
        case "center", "middle": self = .center
        case "right": self = .right
        case "start": self = .start
        case "end": self = .end
        default: return nil
        }
    }

    /// A CSS value, lowercased, as it applies: without `!important`, which changes only which declaration wins.
    static func declared(_ value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespaces).lowercased()
        guard value.hasSuffix("!important") else {
            return value
        }
        return value.dropLast("!important".count).trimmingCharacters(in: .whitespaces)
    }
}

/// A `dir` attribute or `direction` style: which way text runs, and so which side `start` is on.
enum WrittenDirection: Sendable, Hashable {
    case leftToRight, rightToLeft
    /// Each block's own, from its text (`HTMLDisplay.readsRightToLeft`).
    case auto

    init?(value: String) {
        switch WrittenAlignment.declared(value) {
        case "ltr": self = .leftToRight
        case "rtl": self = .rightToLeft
        case "auto": self = .auto
        default: return nil
        }
    }
}

extension HTMLBlockBuilder {
    /// A block element's `dir` and `align` attribute or `direction` and `text-align` style, which the blocks inside it
    /// take until it closes. An inline element's say nothing (browsers copy every run with its computed `text-align`),
    /// and a void one never closes to put the ones before it back.
    mutating func alignmentEffects(of tag: HTMLTag, declarations: [String: String]) -> [Effect] {
        guard Self.isBlockLevel(tag.name), !tag.isSelfClosing else {
            return []
        }
        var effects: [Effect] = []
        if let value = declarations["direction"] ?? tag.value(of: "dir"), let written = WrittenDirection(value: value) {
            effects.append(.direction(previous: direction))
            direction = written
        }
        if let value = declarations["text-align"] ?? tag.value(of: "align"), let written = WrittenAlignment(value: value) {
            effects.append(.alignment(previous: alignment))
            alignment = written
        }
        return effects
    }

    /// The way a block of `content` runs, as the direction open now says, and the side the alignment open now puts it
    /// on, as a browser lays it out: `start`, and nothing said (CSS's initial `start`), on the right of a right-to-left
    /// block, `end` on its left.
    func layoutOfNextBlock(_ content: LeafContent) -> (alignment: HTMLDisplay.Alignment, direction: HTMLDisplay.Direction) {
        let resolved: HTMLDisplay.Direction = switch direction {
        case nil: .natural
        case .leftToRight: .leftToRight
        case .rightToLeft: .rightToLeft
        case .auto: HTMLDisplay.readsRightToLeft(PlainTextProjection.text(of: content)) ? .rightToLeft : .leftToRight
        }
        let rightToLeft = resolved == .rightToLeft
        let side: HTMLDisplay.Alignment = switch alignment {
        case .natural: rightToLeft ? .right : .natural
        case .left: .left
        case .center: .center
        case .right: .right
        case .start: rightToLeft ? .right : .left
        case .end: rightToLeft ? .left : .right
        }
        return (side, resolved)
    }
}
