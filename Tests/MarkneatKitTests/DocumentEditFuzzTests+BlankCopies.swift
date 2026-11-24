import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Random copies, pastes, and ⌘D duplicates among paragraphs emptied (or left only spaces) in lists and quotes, each
/// followed by a save: a copy never puts a block showing nothing at the start of a container more of which follows
/// (`emptiesFollowedInTheirContainers`), which the file has no block for, and a save that reads back as written shows
/// the lists and letters the document did. A chain stops once another edit leaves such a block, and an emptied first
/// paragraph that a copy gives more of its container after it is that same case (only a reload settles either).
extension DocumentEditFuzzTests {
    static let blankCopySources = [
        "- a\n\n  b\n\n  c\n- d\n\npara\n",
        "1. a\n2. b\n   - n\n   - m\n3. c\n",
        "> q\n>\n> - x\n>   y\n\n- [ ] t\n- [x] u\n",
        "- a\n  > q\n  > r\n- b\n\n***\n\n* c\n",
        "para\n\n- a\n-\n- b\n\n```\ncode\n```\n",
        "1) x\n\n   more\n2) y\n\n- z\n",
        "- a\n  - b\n    - c\n\n  d\n- e\n",
        "> - a\n>\n>   b\n> - c\n\nz\n",
        "- [ ] a\n\n  # h\n- [x] b\n  ***\n",
        "1. a\n\n   b\n\n2. c\n\n   > d\n",
        "-   a\n-   b\n\n    c\n-   d\n",
        "3. a\n9. b\n   1. n\n   1. m\n10. c\n",
        "- a\n  ```\n  code\n  ```\n- b\n\n      ind\n",
        "> - a\n>   - b\n>\n>     c\n> - d\n",
        "- a\n\n  | t |\n  | - |\n  | 1 |\n- b\n",
        "* a\n* b\n\n- c\n- d\n\n1. e\n",
        "- [ ] a\n  - [x] b\n\n    c\n- [ ] d\n",
        "> a\n>\n> b\n\n- > c\n  >\n  > d\n"
    ]

    @Test(arguments: blankCopySources.indices)
    func copiesBesideBlankBlocksLeaveNoneStartingAContainer(_ source: Int) {
        // Twenty chains for each seed the other suites run: each is short, and the cases it's for are rare.
        for seed in 1...UInt64(Self.seeds.count * 20) {
            var random = SeededGenerator(seed: seed &* 0x9E37_79B9 &+ UInt64(source) &* 7)
            var document = MarkdownParser.parse(SourceBuffer(Self.blankCopySources[source]))
            for step in 0..<12 where Self.emptiesFollowedInTheirContainers(document).isEmpty {
                let before = String(utf8: MarkdownSerializer.serialize(document).bytes)
                let paragraphs = document.leaves.indices.filter { document.leaves[$0].kind == .paragraph }
                if Int.random(in: 0..<3, using: &random) == 0, let target = paragraphs.randomElement(using: &random) {
                    let text = Bool.random(using: &random) ? "" : "  "
                    _ = document.replaceText(in: 0..<document.content(at: target).length, ofLeaf: target, with: text)
                    continue
                }
                let emptiedFirst = Set(document.leaves.indices.filter { Self.startsBlank(document, at: $0) }.map { document.leaves[$0].id })
                guard let edit = Self.randomCopy(of: &document, using: &random) else {
                    continue
                }
                let context: Comment = "source \(source), seed \(seed), step \(step): \(edit) in \(before.debugDescription)"
                let followed = Self.emptiesFollowedInTheirContainers(document)
                let blankStarts = followed.filter { !emptiedFirst.contains(document.leaves[$0].id) }
                #expect(blankStarts.isEmpty, context)
                let saved = MarkdownSerializer.serialize(document)
                if !saved.isReparsed {
                    let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
                    #expect(DocumentEditTests.lists(of: reread) == DocumentEditTests.lists(of: document), context)
                    #expect(Self.letters(of: reread) == Self.letters(of: document), context)
                    // Read independently of what the save takes for blank: unless the copy gave an emptied first
                    // paragraph more of its container (which the file can't hold), the file shows every block the
                    // document does.
                    if followed.isEmpty {
                        #expect(Self.shownBlocks(reread) == Self.shownBlocks(document), context)
                    }
                }
                document = saved.document
            }
        }
    }

    /// Each block `document` shows, by its containers (numbered as they first appear, ordered items with the numbers
    /// they show, task items with their boxes), its kind (`kindName`), and its text without blanks: all but paragraphs of
    /// nothing but spaces within containers opened before them, and those opening a container as `blank`, as an empty
    /// container's leaf is.
    private static func shownBlocks(_ document: MarkdownDocument) -> [String] {
        var ids: [UInt64: Int] = [:]
        func number(_ id: UInt64) -> Int {
            ids[id] = ids[id] ?? ids.count
            return ids[id] ?? 0
        }
        return document.leaves.indices.compactMap { index in
            let leaf = document.leaves[index]
            let text = PlainTextProjection.text(of: document.content(at: index))
            let blank = leaf.kind == .empty || leaf.kind == .paragraph && text.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\u{2028}" }
            let previous = index > 0 ? document.leaves[index - 1].containers : .root
            guard !blank || leaf.kind == .empty || ContainerPrefixes.sharedDepth(previous, leaf.containers) < leaf.containers.depth else {
                return nil
            }
            let path = leaf.containers.frames.enumerated().map { depth, frame in
                guard case .listItem(let item) = frame else {
                    return "q\(number(frame.id))"
                }
                let shown = item.marker.isOrdered ? document.shownNumber(ofItemAt: depth, around: index).map { "#\($0)" } ?? "#?" : ""
                let box = item.task.map { $0 ? "[x]" : "[ ]" } ?? ""
                return "L\(number(item.listID)).\(number(item.itemID))\(shown)\(box)"
            }
            let letters = String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{2028}" })
            return "\(path.joined(separator: "/")) \(blank ? "blank" : Self.kindName(leaf.kind)) \(letters)"
        }
    }

    /// A leaf kind as a reader sees it: not how it's written (indented code can be written fenced, a heading setext).
    private static func kindName(_ kind: LeafKind) -> String {
        switch kind {
        case .paragraph: "paragraph"
        case .heading(let level, _): "heading \(level)"
        case .code: "code"
        case .thematicBreak: "divider"
        case .tableRow: "row"
        case .htmlBlock: "html"
        case .raw: "raw"
        case .frontMatter: "front matter"
        case .empty: "empty"
        }
    }

    /// Whether the leaf at `index` starts its innermost container showing nothing: an empty container's leaf, or a
    /// paragraph writing nothing that's the container's first.
    private static func startsBlank(_ document: MarkdownDocument, at index: Int) -> Bool {
        let leaf = document.leaves[index]
        guard let innermost = leaf.containers.frames.last else {
            return false
        }
        let opens = index == 0 || !document.leaves[index - 1].containers.frames.contains { $0.id == innermost.id }
        return leaf.kind == .empty || opens && document.writesBlankLines(leaf)
    }
}
