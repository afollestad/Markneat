import Foundation

/// cmark-gfm's own reading of one footnote definition, its footnote option on, which the document parse leaves off
/// (`CMark.swift`): what the walker's merge (`BlockWalker+Footnotes.swift`) and `FootnoteDefinition.blocks(references:)`
/// check theirs against, where a rule of their own could read it otherwise.
struct CMarkFootnotes {
    private let tree: CMarkTree
    /// The definition's node, or `nil` where cmark reads none.
    private let definition: CMarkNode?
    /// How many definitions cmark reads in the text: the one it opens with, and those it nests in that one.
    private let definitionCount: Int
    /// How many lines the text read has.
    private let lineCount: Int

    /// Reads `text`, which opens with the definition of the footnote labelled `labels[0]` (as written, between `[^` and
    /// `]`); the rest are labels of definitions it may nest. cmark drops a definition no reference names, so references
    /// naming them all are added after it.
    init(_ text: ArraySlice<UInt8>, labels: [ArraySlice<UInt8>]) {
        lineCount = SourceBuffer(bytes: Array(text)).lineCount
        // A blank line, which ends any paragraph the references could otherwise continue, then the references.
        var input = Array(text) + Array("\n\n".utf8)
        for label in labels {
            input += Array("[^".utf8) + Array(label) + Array("] ".utf8)
        }
        tree = CMarkTree(parsing: input[...], footnotes: true)
        let definitions = tree.root.children.filter(\.isFootnoteDefinition)
        definition = definitions.first { $0.startLine == 1 }
        definitionCount = definitions.count
    }

    /// How many of the text's lines, from its first, are the definition's: those before the first block outside it
    /// starts, blank ones at its end among them; none where cmark reads no definition. cmark moves a definition after
    /// every other block, but keeps its lines. A paragraph a table split off reports line 0; the table after it reports
    /// the paragraph's first line (`BlockWalker.startLine(of:at:)`), so it gives the start.
    var linesTaken: Int {
        guard definition != nil else {
            return 0
        }
        let next = tree.root.children.lazy.filter { !$0.isFootnoteDefinition && $0.startLine > 0 }.map(\.startLine).min() ?? lineCount + 1
        return max(0, min(next - 1, lineCount))
    }

    /// Whether every line of the text is the definition's.
    var takesEveryLine: Bool {
        linesTaken == lineCount
    }

    /// Whether cmark reads `body`, the definition's text with its opening and indentation taken off line for line
    /// (`FootnoteDefinition.text`), parsed on its own, as the blocks it reads in the definition: the same kinds of block
    /// starting on the same lines, nested alike, code with the same text.
    func readsLikeDefinition(_ body: String) -> Bool {
        guard let definition, definitionCount == 1, takesEveryLine else {
            return false
        }
        let standalone = CMarkTree(parsing: Array(body.utf8)[...])
        return withExtendedLifetime((tree, standalone)) {
            Self.sameBlocks(definition.children, standalone.root.children)
        }
    }

    /// Whether two runs of nodes hold the same blocks; inlines are left out, the footnote references among them read
    /// only where footnotes are on. A loop, not recursion: a note's containers nest without limit, past a task thread's stack.
    private static func sameBlocks(_ lhs: [CMarkNode], _ rhs: [CMarkNode]) -> Bool {
        var pending = [(lhs, rhs)]
        while let (lhs, rhs) = pending.popLast() {
            let (lhs, rhs) = (lhs.filter(\.isBlock), rhs.filter(\.isBlock))
            guard lhs.count == rhs.count else {
                return false
            }
            for (left, right) in zip(lhs, rhs) {
                guard left.typeName == right.typeName, left.startLine == right.startLine else {
                    return false
                }
                // A fence the note leaves open takes in the blank line put before the references.
                if left.isCodeBlock, Self.lineEndsTrimmed(left.literal) != Self.lineEndsTrimmed(right.literal) {
                    return false
                }
                pending.append((left.children, right.children))
            }
        }
        return true
    }

    private static func lineEndsTrimmed(_ literal: String) -> Substring {
        var end = literal.endIndex
        while end > literal.startIndex, literal[literal.index(before: end)].isNewline {
            end = literal.index(before: end)
        }
        return literal[..<end]
    }
}
