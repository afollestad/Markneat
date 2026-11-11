import Foundation

/// Checks that generated Markdown reads back as the content it was written from, so a save never silently drops or
/// restyles text when escaping misses a case.
enum ReparseVerifier {
    /// Whether `lines` (a leaf's content without container prefixes) parse back as `content`, with links resolving
    /// against `references`.
    static func readsBack(_ lines: [String], as kind: LeafKind, content: LeafContent, references: ReferenceTable) -> Bool {
        switch (kind, content) {
        case (.paragraph, .inline(let inline)), (.heading, .inline(let inline)):
            guard !InlineSignature(inline).isEmpty else {
                return true
            }
            let document = MarkdownParser.parse(SourceBuffer(lines.joined(separator: "\n") + "\n"))
            guard document.leaves.count == 1, let leaf = document.leaves.first, leaf.kind.matches(kind),
                  let text = LeafContentReader.extractedText(of: leaf, in: document) else {
                return false
            }
            return InlineSignature(InlineParser.parse(Array(text.utf8), references: references)) == InlineSignature(inline)
        case (.tableRow, .cells(let cells)):
            let parsed = InlineParser.parseCells(Array(lines.joined().utf8), columns: cells.count, references: references)
            return parsed.map(InlineSignature.init) == cells.map(InlineSignature.init)
        case (.code, .text(let text)):
            let document = MarkdownParser.parse(SourceBuffer(lines.joined(separator: "\n") + "\n"))
            guard document.leaves.count == 1, let leaf = document.leaves.first, case .code = leaf.kind else {
                return false
            }
            return LeafContentReader.content(of: leaf, in: document) == .text(text)
        default:
            return true
        }
    }
}

/// What a block says and where it sits, ignoring how its Markdown was written: its kind and containers (and which of
/// them it opens, or continues from the block before) make its structure, apart from its content.
struct BlockSignature: Equatable, CustomStringConvertible {
    struct Block {
        var kind: LeafKind
        var containers: ContainerPath
        /// `nil` leaves the content out of the comparison (and treats the block as not empty).
        var content: LeafContent?
    }

    let structure: String
    let content: String?

    var description: String { structure + " " + (content ?? "") }

    /// The signatures of consecutive blocks, each marking the containers it opens relative to the one before.
    static func sequence(_ blocks: [Block]) -> [BlockSignature] {
        var previous: Block?
        return expressible(blocks).map { block in
            defer { previous = block }
            let structure = "\(frames(of: block, after: previous)) \(kind(of: block, after: previous))"
            return BlockSignature(structure: structure, content: block.content.map(describe))
        }
    }

    static func describe(_ content: LeafContent) -> String {
        switch content {
        case .inline(let inline):
            "\(InlineSignature(inline))"
        case .text(let text):
            String(reflecting: text)
        case .cells(let cells):
            cells.map { "\(InlineSignature($0))" }.joined(separator: " | ")
        case .none:
            ""
        }
    }

    /// The blocks Markdown can hold. An empty paragraph has no Markdown of its own (it's written as a blank line), so
    /// it's left out, unless it's what opens a container: then it's written as that container's bare marker and reads
    /// back as an empty container.
    private static func expressible(_ blocks: [Block]) -> [Block] {
        var kept: [Block] = []
        var before: ContainerPath?
        for block in blocks {
            defer { before = block.containers }
            guard block.kind == .paragraph, let content = block.content, isBlank(content.asInline) else {
                kept.append(block)
                continue
            }
            if ContainerPrefixes.sharedDepth(before ?? .root, block.containers) < block.containers.depth {
                kept.append(Block(kind: .empty, containers: block.containers, content: LeafContent.none))
            }
        }
        return kept
    }

    /// Whether inline content has nothing a paragraph could show: whitespace alone, styled by nothing but breaks. (A
    /// code span of spaces is something.)
    private static func isBlank(_ content: InlineContent) -> Bool {
        content.text.allSatisfy { $0.isWhitespace } && content.spans.allSatisfy { span in
            switch span.style {
            case .softBreak, .hardBreak:
                true
            default:
                false
            }
        }
    }

    /// Each container: a quote or a kind of item, marked `+` where the block opens it (`+new` for a new list).
    private static func frames(of block: Block, after previous: Block?) -> String {
        block.containers.frames.enumerated().map { depth, frame -> String in
            let before = previous.flatMap { depth < $0.containers.depth ? $0.containers.frames[depth] : nil }
            let opens = before?.id != frame.id
            switch frame {
            case .quote:
                return opens ? ">+" : ">"
            case .listItem(let item):
                let mark = (item.marker.isOrdered ? "1." : "-") + (item.task.map { $0 ? "[x]" : "[ ]" } ?? "")
                guard opens else {
                    return mark
                }
                if case .listItem(let other) = before, other.listID == item.listID {
                    return mark + "+"
                }
                return mark + "+new"
            }
        }.joined()
    }

    private static func kind(of block: Block, after previous: Block?) -> String {
        switch block.kind {
        case .heading(let level, _):
            return "h\(level)"
        case .code:
            return "code"
        case .tableRow(let row):
            // Rows of one table, or the first row of another.
            if case .tableRow(let other) = previous?.kind, other.table === row.table {
                return "row"
            }
            return "row+table"
        case .raw:
            return "raw"
        default:
            return "\(block.kind)"
        }
    }
}

/// What inline content says, ignoring how it was written: its text with whitespace runs collapsed, and the runs each
/// style covers, with touching runs of one style merged (`**a****b**` says what `**ab**` does). Links showing their
/// own destination don't count: GFM links a typed URL whether or not the model did, in whichever autolink form fits.
struct InlineSignature: Equatable {
    let text: String
    let styles: [String]

    init(_ content: InlineContent) {
        let units = Array(content.text.utf16)
        text = Self.normalize(content.text)
        var ranges: [String: [Range<Int>]] = [:]
        for span in content.spans where span.range.upperBound <= units.count {
            guard let key = Self.key(span.style) else {
                continue
            }
            let shown = String(decoding: units[span.range], as: UTF16.self)
            if case .link(let link) = span.style, [shown, "http://" + shown, "mailto:" + shown].contains(link.destination) {
                continue
            }
            ranges[key, default: []].append(span.range)
        }
        styles = ranges.flatMap { key, ranges in
            Self.merged(ranges).compactMap { range -> String? in
                let covered = Self.normalize(String(decoding: units[range], as: UTF16.self))
                return covered.isEmpty ? nil : key + "|" + covered
            }
        }.sorted()
    }

    private static func merged(_ ranges: [Range<Int>]) -> [Range<Int>] {
        ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { merged, range in
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
    }

    var isEmpty: Bool { text.isEmpty && styles.isEmpty }

    private static func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "\u{2028}" }).joined(separator: " ")
    }

    private static func key(_ style: InlineStyle) -> String? {
        switch style {
        case .strong:
            "strong"
        case .emphasis:
            "emphasis"
        case .strikethrough:
            "strike"
        case .code:
            "code"
        case .underline:
            "underline"
        case .link(let link):
            "link \(link.destination) \(link.title ?? "")"
        case .image(let image):
            "image \(image.source) \(image.alt) \(image.width ?? 0) \(image.height ?? 0)"
        case .raw:
            "raw"
        case .softBreak, .hardBreak:
            nil
        }
    }
}

private extension LeafKind {
    /// The same kind of block, however its syntax was written.
    func matches(_ other: LeafKind) -> Bool {
        switch (self, other) {
        case (.paragraph, .paragraph):
            true
        case let (.heading(lhs, _), .heading(rhs, _)):
            lhs == rhs
        default:
            false
        }
    }
}
