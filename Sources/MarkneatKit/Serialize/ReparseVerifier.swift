import Foundation

/// Checks that generated Markdown reads back as the content it was written from, so a save never silently drops or
/// restyles text when escaping misses a case.
enum ReparseVerifier {
    /// Whether `lines` (a leaf's content without container prefixes) parse back as `content`, with links resolving
    /// against `references`.
    static func readsBack(_ lines: [String], as kind: LeafKind, content: LeafContent, references: ReferenceTable) -> Bool {
        switch (kind, content) {
        case (.paragraph, .inline(let inline)), (.heading, .inline(let inline)):
            let model = InlineSignature(inline)
            guard !model.isEmpty else {
                return true
            }
            // Read past a line before, as the file holds it after what comes before: alone, a byte order mark the text
            // starts with would start the source, which cmark skips (`ContentExtractor`), and the file reads as text.
            let written = lines.joined(separator: "\n")
            let document = MarkdownParser.parse(SourceBuffer((written.unicodeScalars.first == "\u{FEFF}" ? "\n" : "") + written + "\n"))
            guard document.leaves.count == 1, let leaf = document.leaves.first, leaf.kind.matches(kind),
                  let text = LeafContentReader.extractedText(of: leaf, in: document) else {
                return false
            }
            return InlineSignature(InlineParser.parse(Array(text.utf8), references: references)).readsBack(as: model)
        case (.tableRow, .cells(let cells)):
            let parsed = InlineParser.parseCells(Array(lines.joined().utf8), columns: cells.count, references: references)
            return ContentSignature.cells(parsed.map(InlineSignature.init)).readsBack(as: .cells(cells.map(InlineSignature.init)))
        case (.code, .text(let text)):
            let document = MarkdownParser.parse(SourceBuffer(lines.joined(separator: "\n") + "\n"))
            guard document.leaves.count == 1, let leaf = document.leaves.first, case .code = leaf.kind,
                  case .text(let read) = LeafContentReader.content(of: leaf, in: document) else {
                return false
            }
            // Exactly: code that ends in a blank line is written fenced, which holds it.
            return read == text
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
    let content: ContentSignature?

    var description: String { structure + " " + (content?.description ?? "") }

    /// The signatures of consecutive blocks, each marking the containers it opens relative to the one before. Blocks
    /// `parsed` from a file never open a container or list again, so only a model's are tracked for it (a set insert for
    /// every block of a window, which renumbering a long list makes the whole list).
    static func sequence(_ blocks: [Block], parsed: Bool = false) -> [BlockSignature] {
        var previous: Block?
        var opened: Opened? = parsed ? nil : Opened()
        return expressible(blocks).map { block in
            defer { previous = block }
            let structure = "\(frames(of: block, after: previous, opened: &opened)) \(kind(of: block, after: previous))"
            return BlockSignature(structure: structure, content: block.content.map { describe($0, kind: block.kind) })
        }
    }

    /// A text block's text without the line endings at its end: an HTML or raw block can't end in a blank line (the
    /// file reads one there as the gap after it), so a Return at its end, which the view shows as a new line, isn't a
    /// block that reads back differently.
    static func withoutTrailingLineEndings(_ text: String) -> Substring {
        var trimmed = Substring(text)
        while let last = trimmed.last, last == "\n" || last == "\r" || last == "\r\n" {
            trimmed.removeLast()
        }
        return trimmed
    }

    /// What `content`, a block of `kind`'s, says. Code holds the blank lines at its end (indented code ending in one is
    /// written fenced); the other text blocks can't (`withoutTrailingLineEndings`).
    static func describe(_ content: LeafContent, kind: LeafKind) -> ContentSignature {
        switch content {
        case .inline(let inline):
            .inline(InlineSignature(inline))
        case .text(let text):
            if case .code = kind {
                .text(text)
            } else {
                .text(String(withoutTrailingLineEndings(text)))
            }
        case .cells(let cells):
            .cells(cells.map(InlineSignature.init))
        case .none:
            .none
        }
    }

    /// The blocks Markdown can hold. A blank block (an empty paragraph, or an empty container's leaf) inside the
    /// containers of the block before has no Markdown of its own: it's written as a blank line, so it's left out. One
    /// that opens a container is written as that container's bare marker, which reads back as an empty container,
    /// unless more of the container after it writes something (Return at a quote's start): text, or the marker of a
    /// container inside. Then that block opens the container instead.
    private static func expressible(_ blocks: [Block]) -> [Block] {
        var kept: [Block] = []
        var before: ContainerPath?
        for (index, block) in blocks.enumerated() {
            defer { before = block.containers }
            guard isBlank(block) else {
                kept.append(block)
                continue
            }
            let depth = block.containers.depth
            guard ContainerPrefixes.sharedDepth(before ?? .root, block.containers) < depth else {
                continue
            }
            let rest = blocks[(index + 1)...].prefix { ContainerPrefixes.sharedDepth(block.containers, $0.containers) == depth }
            var last = block.containers
            let writesMore = rest.contains { next in
                defer { last = next.containers }
                return !isBlank(next) || ContainerPrefixes.sharedDepth(last, next.containers) < next.containers.depth
            }
            if !writesMore {
                kept.append(Block(kind: .empty, containers: block.containers, content: LeafContent.none))
            }
        }
        return kept
    }

    private static func isBlank(_ block: Block) -> Bool {
        switch block.kind {
        case .empty:
            true
        case .paragraph:
            block.content.map { isBlank($0.asInline) } ?? false
        default:
            false
        }
    }

    /// Whether inline content has nothing a paragraph could show (`InlineContent.showsNothing`).
    private static func isBlank(_ content: InlineContent) -> Bool {
        content.showsNothing
    }

    /// The containers and lists blocks so far opened.
    private struct Opened {
        var containers: Set<UInt64> = []
        var lists: Set<UInt64> = []
    }

    /// Each container: a quote or a kind of item, marked `+` where the block opens it (`+new` for a new list). A file
    /// opens each container and list once, so one the model opens again after another block (`+again`: an item after
    /// another of its list, a list past a block that parts it) never reads back.
    private static func frames(of block: Block, after previous: Block?, opened: inout Opened?) -> String {
        block.containers.frames.enumerated().map { depth, frame -> String in
            let before = previous.flatMap { depth < $0.containers.depth ? $0.containers.frames[depth] : nil }
            let opens = before?.id != frame.id
            let again = opens && opened?.containers.insert(frame.id).inserted == false ? "again" : ""
            switch frame {
            case .quote:
                return opens ? ">+" + again : ">"
            case .listItem(let item):
                let mark = (item.marker.isOrdered ? "1." : "-") + (item.task.map { $0 ? "[x]" : "[ ]" } ?? "")
                guard opens else {
                    return mark
                }
                if case .listItem(let other) = before, other.listID == item.listID {
                    return mark + "+" + again
                }
                // A list's first item opens it here (one going on from an item of it has it already).
                let newList = opened?.lists.insert(item.listID).inserted ?? true
                return mark + (newList ? "+new" : "+again") + again
            }
        }.joined()
    }

    private static func kind(of block: Block, after previous: Block?) -> String {
        switch block.kind {
        case .heading(let level, _):
            return "h\(level)"
        case .code(let style):
            // With its language, which the editor shows and highlights by: one written so it reads otherwise (spaces
            // cmark trims) reads the file again.
            if case .fenced(_, _, let info) = style, !info.isEmpty {
                return "code " + info
            }
            return "code"
        case .tableRow(let row):
            // Rows of one table, or the first row of another.
            if case .tableRow(let other) = previous?.kind, other.table === row.table {
                return "row"
            }
            return "row+table"
        case .raw(let reason):
            // A note, apart from other raw text: one whose line an edit put a task's box on reads as none, and text after a
            // box the edit took away reads as one (`BlockWalker.isFootnoteDefinition(_:path:startingOn:)`), its label with it.
            return reason == .footnoteDefinition ? "raw footnote" : "raw"
        // Named here rather than described (`"\(kind)"`), which reflects on the value at every block a save checks.
        case .paragraph:
            return "paragraph"
        case .thematicBreak:
            return "thematicBreak"
        case .htmlBlock:
            return "htmlBlock"
        case .frontMatter:
            return "frontMatter"
        case .empty:
            return "empty"
        }
    }
}

/// What a block's content says (`BlockSignature.describe(_:)`), as written and as read back.
enum ContentSignature: Equatable, CustomStringConvertible {
    case inline(InlineSignature)
    case cells([InlineSignature])
    case text(String)
    case none

    var description: String {
        switch self {
        case .inline(let inline):
            "\(inline)"
        case .cells(let cells):
            cells.map(\.description).joined(separator: " | ")
        case .text(let text):
            String(reflecting: text)
        case .none:
            ""
        }
    }

    /// Whether content read back from a file (this) shows what the model's did, inline content as
    /// `InlineSignature.readsBack(as:)` says.
    func readsBack(as model: ContentSignature) -> Bool {
        switch (self, model) {
        case (.inline(let read), .inline(let model)):
            read.readsBack(as: model)
        case (.cells(let read), .cells(let model)):
            read.count == model.count && zip(read, model).allSatisfy { $0.readsBack(as: $1) }
        default:
            self == model
        }
    }
}

/// What inline content says, ignoring how it was written: its text with whitespace runs collapsed but hard breaks
/// kept apart from them (a soft break that the file reads as hard, or the reverse, changes the lines it shows; breaks
/// at the end show a line too, unless they're all there is), and the runs each style covers, with touching runs of one
/// style merged (`**a****b**` says what `**ab**` does). Links showing their own destination are kept apart
/// (`selfLinks`), and compared one way only (`readsBack(as:)`).
struct InlineSignature: Equatable, CustomStringConvertible {
    /// Stands for a hard break in `text`.
    private static let hardBreak: Character = "\u{E000}"
    private static let breakUnit: UInt16 = 0xE000

    let text: String
    let styles: [String]
    /// Each link showing its own destination, as where it starts (how many characters of the text, whitespace and
    /// breaks aside, come before it) and its text, sorted. Where it starts keeps a link the file drops from matching
    /// another copy of its address that GFM links instead.
    let selfLinks: [String]

    var description: String {
        "InlineSignature(text: \(String(reflecting: text)), styles: \(styles), selfLinks: \(selfLinks))"
    }

    /// Whether this, read back from a file, shows what `model` does: the same text and styles, and every link of the
    /// model's that shows its own destination. The file can have more of those: GFM links a typed URL the model
    /// doesn't link yet, in whichever autolink form fits. It mustn't have fewer, which happens where the text around a
    /// bare URL stops GFM from linking it (a `[` still open before it, a `-` typed onto an address's end).
    func readsBack(as model: InlineSignature) -> Bool {
        guard text == model.text else {
            return false
        }
        guard styles == model.styles else {
            // A raw run read as text links nothing of its own: an address in it would link the text after it too.
            return Self.showsRawAsText(styles, model.styles) && selfLinks == model.selfLinks
        }
        var available = selfLinks
        for link in model.selfLinks {
            guard let index = available.firstIndex(of: link) else {
                return false
            }
            available.remove(at: index)
        }
        return true
    }

    init(_ content: InlineContent) {
        let units = Array(content.text.utf16)
        var marked = units
        for span in content.spans where span.range.upperBound <= units.count {
            if case .hardBreak = span.style {
                span.range.forEach { marked[$0] = Self.breakUnit }
            }
        }
        text = Self.collapsed(marked[...], partingBreaks: true)
        var ranges: [String: [Range<Int>]] = [:]
        var selfLinks: [String] = []
        // How many characters, whitespace and breaks aside, come before each offset: built once, as a paragraph can hold
        // thousands of links.
        lazy var counted: [Int] = marked.reduce(into: [0]) { counts, unit in
            counts.append(counts[counts.count - 1] + (Self.isSpace(unit) || unit == Self.breakUnit ? 0 : 1))
        }
        for span in content.spans where span.range.upperBound <= units.count {
            guard let key = Self.key(span.style) else {
                continue
            }
            if case .link(let link) = span.style,
               link.ownAddressScheme(showing: String(decoding: units[span.range], as: UTF16.self)) != nil {
                selfLinks.append("\(counted[span.range.lowerBound])|" + Self.collapsed(units[span.range]))
                continue
            }
            ranges[key, default: []].append(span.range)
        }
        self.selfLinks = selfLinks.sorted()
        styles = ranges.flatMap { key, ranges in
            Self.merged(ranges).compactMap { range -> String? in
                let covered = Self.collapsed(units[range])
                return covered.isEmpty ? nil : key + "|" + covered
            }
        }.sorted()
    }

    /// Whether the styles a file reads (`file`) are `model`'s but for raw runs it reads as the text they show. A raw run
    /// is written as it is (`InlineSerializer`), so one an edit took out of reading as HTML (`<a hr"ef="u">` while its
    /// quote is retyped) shows the same characters as text, here and in any renderer; the model keeps it raw, so the tag
    /// finished reads as HTML again, rather than a re-read making it text, which would then escape it. Both are sorted.
    private static func showsRawAsText(_ file: [String], _ model: [String]) -> Bool {
        var fileIndex = 0
        for style in model {
            if fileIndex < file.count, file[fileIndex] == style {
                fileIndex += 1
            } else if !style.hasPrefix("raw|") {
                return false
            }
        }
        return fileIndex == file.count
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

    /// Whether a UTF-16 unit is whitespace (a line separator included).
    private static func isSpace(_ unit: UInt16) -> Bool {
        // Most text is below U+1680, the first space past Latin-1: the property's lookup is slow for every unit of a block.
        unit < 0x1680 ? unit == 0x20 || (0x09...0x0D).contains(unit) || unit == 0x85 || unit == 0xA0
            : Unicode.Scalar(unit)?.properties.isWhitespace ?? false
    }

    /// The text of `units` with each run of whitespace as one space, and none at its ends. With `partingBreaks`, each
    /// hard break (`hardBreak`) is a word of its own whatever the spaces around it, and breaks alone are nothing.
    static func collapsed(_ units: ArraySlice<UInt16>, partingBreaks: Bool = false) -> String {
        var collapsed: [UInt16] = []
        collapsed.reserveCapacity(units.count)
        var startsWord = false
        var hasText = false
        for index in units.indices {
            let unit = units[index]
            let isBreak = partingBreaks && unit == breakUnit
            let isSpace = isSpace(unit)
            if isSpace || isBreak, !standsAlone(index, in: units) {
                return collapsedByCharacter(units, partingBreaks: partingBreaks)
            }
            if isSpace {
                startsWord = true
                continue
            }
            if startsWord || isBreak, !collapsed.isEmpty {
                collapsed.append(0x20)
            }
            collapsed.append(unit)
            startsWord = isBreak
            hasText = hasText || !isBreak
        }
        return hasText ? String(decoding: collapsed, as: UTF16.self) : ""
    }

    /// Whether the unit at `index`, a space or hard break, is surely a character by itself: a combining mark after it, or
    /// a prefix before it, would make it part of one, which `collapsedByCharacter(_:partingBreaks:)` reads.
    private static func standsAlone(_ index: Int, in units: ArraySlice<UInt16>) -> Bool {
        // Nothing below U+0300 joins its neighbors, nor do dashes, quotes, breaks and an image's stand-in.
        let joinsNothing = { (unit: UInt16) in unit < 0x300 || (0x2010...0x2029).contains(unit) || unit == breakUnit || unit == 0xFFFC }
        return (index == units.startIndex || joinsNothing(units[index - 1])) && (index + 1 == units.endIndex || joinsNothing(units[index + 1]))
    }

    /// `collapsed(_:partingBreaks:)` for any text: whole characters at a time, which is slow.
    static func collapsedByCharacter(_ units: ArraySlice<UInt16>, partingBreaks: Bool) -> String {
        var text = String(decoding: units, as: UTF16.self)
        if partingBreaks {
            text = text.replacingOccurrences(of: String(hardBreak), with: " \(hardBreak) ")
        }
        let words = text.split(whereSeparator: \.isWhitespace)
        return partingBreaks && words.allSatisfy { $0 == String(hardBreak) } ? "" : words.joined(separator: " ")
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
        case .footnoteReference(let label):
            "footnote \(label)"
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

extension InlineContent {
    /// Whether this shows nothing a paragraph keeps: spaces and tabs alone, with line breaks (a soft break's space, a
    /// hard break's line separator), styled by nothing but breaks and emphasis. Any other character is text, written as
    /// such (a line feed typed as text as `&#10;`), a no-break space among them. (A code span of spaces is something,
    /// and so is a blank kept as the file wrote it with more than blanks, `&#32;`, but a break's.) Spans over nothing
    /// write nothing, as `InlineSerializer` drops them.
    var showsNothing: Bool {
        // The text first: most content shows something at its first character.
        guard text.utf16.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x2028 }) else {
            return false
        }
        var hardBreaks = IndexSet()
        for span in spans where !span.range.isEmpty {
            switch span.style {
            case .hardBreak:
                hardBreaks.insert(integersIn: span.range)
            case .softBreak:
                continue
            default:
                // Emphasis over blanks is written as nothing too (`InlineSerializer.showsOnlyBreaks`).
                guard span.style.isEmphasisLike else {
                    return false
                }
            }
        }
        let writesNothing = { (origin: InlineOrigin) in
            origin.source.utf8.allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
                || hardBreaks.contains(integersIn: origin.displayRange)
        }
        guard origins.allSatisfy(writesNothing) else {
            return false
        }
        return text.utf16.enumerated().allSatisfy { offset, unit in unit != 0x2028 || hardBreaks.contains(offset) }
    }
}
