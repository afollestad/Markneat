import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Source mode's colors for fenced code that names a language `CodeTokenizer` knows, the rendered view's
/// (`CodeColors`): each block is tokenized whole, as the rendered view tokenizes a code block, so a comment or string
/// over several lines colors every line it covers, then its tokens are laid over the lines being colored.
///
/// A block is tokenized when a line of it is first colored, and kept while coloring reaches it: an edit drops only the
/// blocks whose lines it touched and moves the ones below it, so typing near a large block on screen doesn't tokenize it
/// again. A block is found by where its lines start and the fence that opened it, so one an edit opened, closed, or named
/// another language is tokenized afresh.
extension SourceHighlighter {
    /// A fenced block's tokens, split at its lines' ends.
    struct CodeBlockColors {
        /// The block's lines in the text, from its first line of code through the line that ends it, or to the text's end.
        var range: NSRange
        let open: MarkdownLineLexer.OpenFence
        /// In the text as it was when the block was tokenized, in order and apart; none for a block longer than
        /// `CodeColors.maximumLength`, which shows uncolored as the rendered view shows one.
        let runs: [CodeToken]
        /// How far edits above the block have moved it since.
        var offset = 0
    }

    /// Colors `range`, a line's code in the block `open` opened, which names a language, with the block's tokens.
    func colorCode(
        _ range: NSRange,
        onLineAt lineStart: Int,
        openedBy open: MarkdownLineLexer.OpenFence,
        in text: NSString,
        layoutManager: NSLayoutManager
    ) {
        guard let block = codeBlock(holdingLineAt: lineStart, openedBy: open, in: text), !block.runs.isEmpty else {
            return
        }
        // The first run ending past the line's code.
        let start = range.location - block.offset
        var low = 0
        var high = block.runs.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(block.runs[middle].range) <= start {
                low = middle + 1
            } else {
                high = middle
            }
        }
        for run in block.runs[low...] {
            let moved = NSRange(location: run.range.location + block.offset, length: run.range.length)
            guard moved.location < NSMaxRange(range) else {
                break
            }
            let clipped = NSIntersectionRange(moved, range)
            if clipped.length > 0 {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: CodeColors.color(for: run.kind), forCharacterRange: clipped)
            }
        }
    }

    /// Drops the blocks an edit touched, from `lineStart`, the line above the one holding the edit's start, through the
    /// line holding its last character, and moves the ones below it along. `edited` and `text` are as edited.
    func moveCodeBlocks(past edited: NSRange, changeInLength delta: Int, from lineStart: Int, in text: NSString) {
        guard !codeBlocks.isEmpty else {
            return
        }
        let last = min(max(NSMaxRange(edited) - (edited.length > 0 ? 1 : 0), 0), text.length)
        // Where the lines the edit left as they were start, in the text from before it.
        let unchanged = NSMaxRange(text.lineRange(for: NSRange(location: last, length: 0))) - delta
        codeBlocks = codeBlocks.compactMap { block in
            if NSMaxRange(block.range) <= lineStart {
                return block
            }
            guard block.range.location >= unchanged else {
                return nil
            }
            var moved = block
            moved.range.location += delta
            moved.offset += delta
            return moved
        }
    }

    /// The tokens of the block holding the line at `lineStart`, tokenized now unless they're kept.
    private func codeBlock(
        holdingLineAt lineStart: Int,
        openedBy open: MarkdownLineLexer.OpenFence,
        in text: NSString
    ) -> CodeBlockColors? {
        guard let language = open.language else {
            return nil
        }
        let start = stateStart(containing: lineStart)
        if let block = codeBlocks.first(where: { $0.range.location == start && $0.open == open }) {
            return block
        }
        let block: CodeBlockColors
        if let end = stateEnd(from: start, within: CodeColors.maximumLength, in: text) {
            let runs = Self.codeRuns(from: start, to: end, openedBy: open, language: language, in: text)
            block = CodeBlockColors(range: NSRange(location: start, length: end - start), open: open, runs: runs)
        } else {
            block = CodeBlockColors(range: NSRange(location: start, length: text.length - start), open: open, runs: [])
        }
        // A block kept here under another fence, its opener edited since.
        codeBlocks.removeAll { $0.range.location == start }
        codeBlocks.append(block)
        return block
    }

    /// The tokens of the block whose lines run from `start` to `end`, each split where its lines end, in the text's
    /// coordinates. The lines' code, past their quote markers, is tokenized as one text, a line feed after each line.
    private static func codeRuns(
        from start: Int,
        to end: Int,
        openedBy open: MarkdownLineLexer.OpenFence,
        language: CodeLanguage,
        in text: NSString
    ) -> [CodeToken] {
        var code = ""
        var lines: [CodeLine] = []
        var offset = 0
        var location = start
        while location < end {
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            let content = contentRange(of: lineRange, in: text)
            let result = MarkdownLineLexer.lex(text.substring(with: content), startingIn: .fencedCode(open))
            // The closer, or a line leaving the fence's quote, ends it.
            guard result.next == .fencedCode(open) else {
                break
            }
            if let token = result.tokens.first(where: { $0.kind == .codeBlock }) {
                let lineCode = NSRange(location: content.location + token.range.lowerBound, length: token.range.count)
                lines.append(CodeLine(location: lineCode.location, offset: offset, length: lineCode.length))
                code += text.substring(with: lineCode)
                offset += lineCode.length
            }
            code += "\n"
            offset += 1
            location = NSMaxRange(lineRange)
        }
        var runs: [CodeToken] = []
        var first = 0
        for token in CodeTokenizer.tokens(in: code, language: language) {
            let tokenEnd = NSMaxRange(token.range)
            while first < lines.count, lines[first].offset + lines[first].length <= token.range.location {
                first += 1
            }
            var index = first
            while index < lines.count, lines[index].offset < tokenEnd {
                let line = lines[index]
                let lower = max(token.range.location, line.offset)
                let upper = min(tokenEnd, line.offset + line.length)
                if upper > lower {
                    runs.append(CodeToken(range: NSRange(location: line.location + lower - line.offset, length: upper - lower), kind: token.kind))
                }
                index += 1
            }
        }
        return runs
    }
}

/// A line's code in a fenced block: where it is in the text, and where in the block's code as tokenized.
private struct CodeLine {
    let location: Int
    let offset: Int
    let length: Int
}
