import Foundation

/// What a copy's Markdown loses at its ends besides a trailing line break (`DocumentFragment.trailingBreak`), which
/// Markneat's own pasteboard type carries beside it so a cut pasted back gives back what it took: without it, a cut
/// across a paragraph's break pasted back would run the paragraphs together, and ` today` cut after a bare link and
/// pasted back would join the link (`followingPaste(_:)`).
public struct CopyEdges: Sendable, Hashable, Codable {
    /// The spaces and tabs the copy's first block's text starts with, which its Markdown drops from a paragraph line's
    /// start (`MarkdownEscaper.protectLineStarts`), or all of the copy, when that's all it is: plain ones, a soft
    /// break's, and emphasis's, which the Markdown moves out of it, but not those a style writes itself (a code span's,
    /// a link's text's), which it keeps.
    public var leadingBlanks: String
    /// The spaces and tabs the copy's last block's text ends with, past its leading ones, which its Markdown drops too.
    public var trailingBlanks: String
    /// How many containers the copy's first block is in, when it's an empty paragraph (a copy starting at a paragraph's
    /// end, or one a save writes as blank lines, `writesBlankLines`): at the copy's top level (`0`) its Markdown writes
    /// nothing, and in an item or a quote that container alone (`-`), which reads back holding no paragraph, so joins no
    /// text a paste lands in, or, where the copy's next block is in that container too, nothing more of it.
    public var emptyFirst: Int?
    /// How many containers the copy's last block is in, when it's an empty paragraph (a copy ending at a paragraph's
    /// start), as `emptyFirst`.
    public var emptyLast: Int?

    public init(leadingBlanks: String = "", trailingBlanks: String = "", emptyFirst: Int? = nil, emptyLast: Int? = nil) {
        self.leadingBlanks = leadingBlanks
        self.trailingBlanks = trailingBlanks
        self.emptyFirst = emptyFirst
        self.emptyLast = emptyLast
    }

    /// The edges of `document`, a copy (`MarkdownDocument.fragment(from:to:)`) of more than one block when `apart`. The
    /// blanks come only from an end the copy cut or an edit left, which holds its content: one copied whole from the
    /// file has none at its ends, and a long one is never read again.
    init(of document: MarkdownDocument, apart: Bool) {
        self.init()
        guard let last = document.leaves.indices.last else {
            return
        }
        func inline(at index: Int) -> InlineContent? {
            guard document.leaves[index].kind.holdsInlineText, case .edited(let body) = document.leaves[index].body,
                  case .inline(let inline) = body.content else {
                return nil
            }
            return inline
        }
        let first = inline(at: 0)
        let leading = first.map(Self.leadingBlanks) ?? 0
        leadingBlanks = first.map { String(decoding: Array($0.text.utf16.prefix(leading)), as: UTF16.self) } ?? ""
        if let end = last == 0 ? first : inline(at: last) {
            let trailing = Self.trailingBlanks(in: end, past: last == 0 ? leading : 0)
            trailingBlanks = String(decoding: Array(end.text.utf16.suffix(trailing)), as: UTF16.self)
        }
        guard apart else {
            return
        }
        func emptyEnd(at index: Int) -> Int? {
            document.writesBlankLines(document.leaves[index]) ? document.leaves[index].containers.depth : nil
        }
        emptyFirst = emptyEnd(at: 0)
        emptyLast = emptyEnd(at: last)
    }

    /// Puts back in `document`, a copy's Markdown read back, what the Markdown lost at its ends. An empty end in a
    /// container that read back as the container alone becomes a paragraph again, and one that read back as nothing goes
    /// back in its neighbor's containers, as deep as it was (found at its end of what the Markdown gave, the last first);
    /// one at the top goes back in.
    func restore(in document: inout MarkdownDocument) {
        let count = document.leaves.count
        let paragraph: [(kind: LeafKind, content: LeafContent)] = [(kind: .paragraph, content: .inline(.empty))]
        func containers(_ depth: Int, besides neighbor: Leaf?) -> ContainerPath {
            depth <= 0 ? .root : ContainerPath(Array((neighbor?.containers.frames ?? []).prefix(depth)))
        }
        // The end's own container alone, not an empty one inside it the copy holds next to it.
        func isContainerAlone(_ index: Int, _ depth: Int) -> Bool {
            depth > 0 && document.leaves[index].kind == .empty && document.leaves[index].containers.depth == depth
        }
        if let depth = emptyLast {
            // One leaf read back as a container alone is the first end's, when that's in a container too.
            if count > ((emptyFirst ?? 0) > 0 ? 1 : 0), isContainerAlone(count - 1, depth) {
                document.changeKind(at: count - 1, to: .paragraph)
            } else {
                document.insert(paragraph, at: document.leaves.count, containers: containers(depth, besides: document.leaves.last))
            }
        }
        if let depth = emptyFirst {
            if count > 0, isContainerAlone(0, depth) {
                document.changeKind(at: 0, to: .paragraph)
            } else {
                document.insert(paragraph, at: 0, containers: containers(depth, besides: document.leaves.first))
            }
        }
        let leading = InlineContent(plain: String(leadingBlanks.prefix(while: Self.isBlank)))
        let trailing = InlineContent(plain: String(trailingBlanks.prefix(while: Self.isBlank)))
        guard let last = document.leaves.indices.last else {
            if leading.length > 0 {
                document.insert([(kind: .paragraph, content: .inline(leading))], at: 0, containers: .root)
            }
            return
        }
        // Blanks the Markdown kept are there already.
        if leading.length > 0, case .inline(let inline)? = inlineText(at: 0, in: document), !(inline.text.first.map(Self.isBlank) ?? false) {
            document.replaceContent(at: 0, with: .inline(leading.appending(inline)))
        }
        if trailing.length > 0, case .inline(let inline)? = inlineText(at: last, in: document), !(inline.text.last.map(Self.isBlank) ?? false) {
            document.replaceContent(at: last, with: .inline(inline.appending(trailing)))
        }
    }

    /// `text` with the blanks a copy of it lost at its ends, where it holds neither already: a paste of the copy's
    /// Markdown as plain text. An empty end's blanks are the copy's first or last line, which the Markdown left out.
    public func surrounding(_ text: String) -> String {
        let leading = emptyFirst == nil && !(text.first.map(Self.isBlank) ?? false) ? leadingBlanks : ""
        let trailing = emptyLast == nil && !(text.last.map(Self.isBlank) ?? false) ? trailingBlanks : ""
        return leading + text + trailing
    }

    private func inlineText(at index: Int, in document: MarkdownDocument) -> LeafContent? {
        document.leaves[index].kind.holdsInlineText ? document.content(at: index) : nil
    }

    /// How many blanks `inline`'s text starts with that no style writing them itself covers (`writesOwnBlanks`).
    private static func leadingBlanks(in inline: InlineContent) -> Int {
        let run = inline.text.utf16.prefix(while: isBlankUnit).count
        return inline.spans.filter { writesOwnBlanks($0) && $0.range.lowerBound < run }.map(\.range.lowerBound).min() ?? run
    }

    /// How many blanks `inline`'s text ends with, short of its first `past` units, that no style writing them itself
    /// covers.
    private static func trailingBlanks(in inline: InlineContent, past: Int) -> Int {
        let run = min(inline.text.utf16.reversed().prefix(while: isBlankUnit).count, inline.length - past)
        let start = inline.length - run
        return inline.length - (inline.spans.filter { writesOwnBlanks($0) && $0.range.upperBound > start }.map(\.range.upperBound).max() ?? start)
    }

    /// Whether `span` writes the blanks at its edges itself (a code span, a link's text), so a copy's Markdown keeps
    /// them: a soft break at a line's start or a paragraph's end writes nothing, and emphasis moves its blanks out of
    /// its delimiters, where the Markdown drops them.
    private static func writesOwnBlanks(_ span: InlineSpan) -> Bool {
        if span.range.isEmpty || span.style.isEmphasisLike {
            return false
        }
        if case .softBreak = span.style {
            return false
        }
        return true
    }

    private static func isBlankUnit(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09
    }

    private static func isBlank(_ character: Character) -> Bool {
        character == " " || character == "\t"
    }
}
