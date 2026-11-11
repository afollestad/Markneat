import Foundation

/// How a leaf's body is written: copied, or as lines under new prefixes.
enum Body {
    case verbatim(Range<Int>)
    /// The leaf as `kind` (which can differ from the model's, as when indented code is written fenced), its lines
    /// without container prefixes, and whether verification compares its content: text generated from content, or
    /// moved code, HTML, and raw blocks, whose bytes are their content. A divider's lines are left empty, to be picked
    /// once what comes before it is written.
    case lines(LeafKind, [Line], comparesContent: Bool)
}

extension Writer {
    /// How `leaf` is written: verbatim when its bytes still fit where it sits, otherwise as lines.
    mutating func body(of leaf: Leaf, containers: ContainerPath, opening: Int) -> Body {
        let closesItem = previous.map { previous in
            previous.containers.frames.dropFirst(ContainerPrefixes.sharedDepth(previous.containers, containers)).contains(where: Self.isItem)
        } ?? false
        let opensItem = containers.frames.dropFirst(opening).contains(where: Self.isItem)
        var lines: [Line]
        switch leaf.body {
        case .source(let range) where containers === leaf.containers:
            return .verbatim(range)
        case .source(let range):
            lines = movedLines(range, kind: leaf.kind, prefixedFor: leaf.containers)
        case let .moved(range, prefixedFor):
            lines = movedLines(range, kind: leaf.kind, prefixedFor: prefixedFor)
        case .edited:
            return regenerated(leaf, opensItem: opensItem, closesItem: closesItem)
        }
        let isIndented = lines.first.map { $0.text.first == 32 || $0.text.first == 9 } ?? false
        switch leaf.kind {
        case .thematicBreak where opensItem || (lines.first?.text.drop { $0 == 32 || $0 == 9 }.first == UInt8(ascii: "-") && !followsBlankLine):
            // Its own rule would read as something else here (`Writer.thematicBreak`).
            return .lines(.thematicBreak, [], comparesContent: false)
        case .code where closesItem && isIndented, .code(.indented) where opensItem:
            // Code's indent is its own; a list ending right above would claim it, and one starting on its line
            // would count it toward the item's.
            return regenerated(leaf, opensItem: opensItem, closesItem: closesItem)
        default:
            break
        }
        var isText: Bool
        switch leaf.kind {
        case .code, .htmlBlock, .raw, .frontMatter:
            isText = true
        default:
            isText = false
        }
        // A list now ending right above takes in a first line that starts indented, as more of its last item. (Code was
        // regenerated above; an HTML or raw block's few leading spaces don't change it, so its trimmed text isn't
        // compared with the indented original.)
        if closesItem, isIndented, let first = lines.first?.text {
            lines[0].text = Array(first.drop { $0 == 32 || $0 == 9 })
            isText = false
        }
        return .lines(leaf.kind, lines, comparesContent: isText)
    }

    /// Writes lines under `containers`' prefixes, the first after the markers of the frames from `opening` on.
    mutating func emit(_ lines: [Line], containers: ContainerPath, opening: Int) {
        for (index, line) in lines.enumerated() {
            if index == 0 {
                let prefixed = ContainerPrefixes.firstLine(containers, opening: opening) + line.text
                output += line.text.isEmpty ? Self.trimmingSpaces(prefixed) : prefixed
            } else if line.isLazy {
                output += line.text
            } else if line.text.isEmpty {
                output += ContainerPrefixes.blankLine(containers, depth: containers.depth)
            } else {
                output += ContainerPrefixes.continuation(containers) + line.text
            }
            output += line.ending
        }
    }

    /// A divider, written as `---` only where nothing else can read it: after a blank line (directly under text, it
    /// underlines a setext heading) and not first in the file (where `---` opens front matter). A list marker on the
    /// same line takes `___` (`- ---` and `* ***` are dividers themselves); anywhere else, `***`.
    func thematicBreak(containers: ContainerPath, opening: Int) -> String {
        if containers.frames.dropFirst(opening).contains(where: Self.isItem) {
            return "___"
        }
        return followsBlankLine ? "---" : "***"
    }

    // MARK: Lines

    /// Source lines with the prefixes they were written for removed: what follows each line's container markers.
    ///
    /// Tabs in the columns the leaf's own syntax takes (a code block's indent, a paragraph's leading space) become
    /// spaces: a tab's width depends on the column it starts at, which new prefixes change, so kept as a tab it could
    /// take more or fewer of them. Every tab past those columns is content (Go code, a Makefile recipe) and stays.
    private func movedLines(_ range: Range<Int>, kind: LeafKind, prefixedFor containers: ContainerPath) -> [Line] {
        let source = document.source
        let extractor = ContentExtractor(source: source)
        var lines: [Line] = []
        var syntaxColumns: Int?
        var line = source.line(containing: range.lowerBound)
        while line < source.lineCount, source.lineStarts[line] < range.upperBound {
            let lineRange = source.lineRange(line)
            let cursor = extractor.stripContainers(lineRange, containers: containers, isFirstLine: lines.isEmpty)
            let rest = cursor.rest
            // A fence's body loses as many columns of indent as the fence had.
            let limit = syntaxColumns ?? Self.syntaxColumns(of: kind, fenceIndent: min(cursor.indent, 3))
            syntaxColumns = limit
            var column = cursor.column + rest.padding
            var expanded = rest.padding
            var text = Array(repeating: UInt8(ascii: " "), count: rest.padding)
            var index = rest.range.lowerBound
            while index < rest.range.upperBound, expanded < limit, source.bytes[index] == 32 || source.bytes[index] == 9 {
                let width = source.bytes[index] == 9 ? 4 - column % 4 : 1
                text += repeatElement(UInt8(ascii: " "), count: width)
                column += width
                expanded += width
                index += 1
            }
            lines.append(Line(
                text: text + source.bytes[index..<rest.range.upperBound],
                ending: Array(source.bytes[rest.range.upperBound..<lineRange.upperBound]),
                isLazy: cursor.isLazy && !lines.isEmpty
            ))
            line += 1
        }
        return lines
    }

    /// The leaf rendered from its content, re-parsed to check it reads back, and rendered in safe mode when it
    /// doesn't. Indented code that opens a list item or follows one is written fenced: its indent would otherwise
    /// count toward the item's.
    private mutating func regenerated(_ leaf: Leaf, opensItem: Bool, closesItem: Bool) -> Body {
        guard leaf.kind != .thematicBreak else {
            return .lines(.thematicBreak, [], comparesContent: false)
        }
        let content = LeafContentReader.content(of: leaf, in: document)
        var kind = leaf.kind
        if kind == .code(.indented), opensItem || closesItem {
            kind = .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: ""))
        }
        var lines = LeafRenderer.lines(kind: kind, content: content, safe: false)
        if !ReparseVerifier.readsBack(lines, as: kind, content: content, references: document.references) {
            lines = LeafRenderer.lines(kind: kind, content: content, safe: true)
            if !ReparseVerifier.readsBack(lines, as: kind, content: content, references: document.references) {
                unverified.insert(leaf.id)
            }
        }
        if closesItem, !Self.isCode(kind), let first = lines.first {
            lines[0] = String(first.drop { $0 == " " || $0 == "\t" })
        }
        return .lines(kind, lines.map { Line(text: Array($0.utf8), ending: lineEnding) }, comparesContent: true)
    }

    // MARK: Checks

    /// How many leading columns a leaf's own syntax takes from each line: an indented code block's 4, a fenced one's
    /// fence indent, all of a paragraph's (CommonMark drops them), and none of an HTML, raw, or front matter block's.
    private static func syntaxColumns(of kind: LeafKind, fenceIndent: Int) -> Int {
        switch kind {
        case .code(.indented):
            4
        case .code(.fenced):
            fenceIndent
        case .htmlBlock, .raw, .frontMatter:
            0
        default:
            .max
        }
    }

    private static func isCode(_ kind: LeafKind) -> Bool {
        if case .code = kind {
            return true
        }
        return false
    }

    static func isItem(_ frame: ContainerFrame) -> Bool {
        if case .listItem = frame {
            return true
        }
        return false
    }
}
