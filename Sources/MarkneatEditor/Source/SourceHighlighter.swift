import AppKit
import MarkneatKit

/// Colors the lines on screen with `MarkdownLineLexer`, as temporary attributes, which never touch the text or its undo.
///
/// Lines carry state (inside a fence, inside front matter), so each line's starting state is cached from the top down
/// as far as anything was colored. An edit truncates the cache at its line; scrolling extends it.
///
/// Coloring happens as the text view is about to draw (`SourceTextView.viewWillDraw()`), for whichever visible lines
/// haven't been colored since the last edit. So scrolling, resizing, and the first draw at a real size all color what
/// they expose, however many come before a draw, and nothing reaches the screen uncolored.
@MainActor
final class SourceHighlighter {
    var theme: SourceTheme {
        didSet {
            colored = nil
            textView?.needsDisplay = true
        }
    }

    private weak var textView: NSTextView?
    /// Line starts and the state each line starts in, contiguous from the top.
    private var lineStarts: [Int] = [0]
    private var lineStates: [MarkdownLineLexer.State] = [.normal]
    /// The lines colored since the last edit or theme change.
    private var colored: NSRange?

    init(textView: NSTextView, theme: SourceTheme) {
        self.textView = textView
        self.theme = theme
    }

    /// Forgets every line state from the line holding `location` on.
    func invalidate(from location: Int) {
        let line = cachedLineIndex(containing: location)
        lineStarts.removeSubrange((line + 1)...)
        lineStates.removeSubrange((line + 1)...)
        colored = nil
    }

    func invalidateAll() {
        lineStarts = [0]
        lineStates = [.normal]
        colored = nil
    }

    /// Colors the visible lines not colored yet; called as the text view is about to draw.
    func highlightIfNeeded() {
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
              !textView.visibleRect.isEmpty else {
            return
        }
        let text = (textView.textStorage?.string ?? "") as NSString
        guard text.length > 0 else {
            return
        }
        let visibleRect = textView.visibleRect.offsetBy(dx: -textView.textContainerOrigin.x, dy: -textView.textContainerOrigin.y)
        // Lays out the visible rect if it isn't yet: with non-contiguous layout, asking without layout finds only what
        // happened to be laid out already, as little as the first line of a file just loaded.
        let glyphs = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let lines = text.lineRange(for: characters)
        if let colored, NSIntersectionRange(colored, lines) == lines {
            return
        }
        highlight(lines, in: text, layoutManager: layoutManager)
        // Ranges that touch or overlap merge; a jump elsewhere starts over, so going back colors those lines again.
        if let colored, NSMaxRange(lines) >= colored.location, NSMaxRange(colored) >= lines.location {
            self.colored = NSUnionRange(colored, lines)
        } else {
            colored = lines
        }
    }

    /// Colors every line in `range`, which starts and ends on line boundaries.
    func highlight(_ range: NSRange, in text: NSString, layoutManager: NSLayoutManager) {
        var state = state(at: range.location, in: text)
        var location = range.location
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        while location < NSMaxRange(range) {
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            let content = Self.contentRange(of: lineRange, in: text)
            let line = text.substring(with: content)
            let result = MarkdownLineLexer.lex(line, startingIn: state, isFirstLine: location == 0)
            for token in result.tokens {
                let tokenRange = NSRange(location: content.location + token.range.lowerBound, length: token.range.count)
                layoutManager.addTemporaryAttributes(theme.attributes(for: token.kind), forCharacterRange: tokenRange)
            }
            state = result.next
            location = NSMaxRange(lineRange)
            record(lineStart: location, state: state, length: text.length)
        }
    }

    /// The state the line starting at `location` begins in, scanning down from the last cached line.
    private func state(at location: Int, in text: NSString) -> MarkdownLineLexer.State {
        while let lastStart = lineStarts.last, lastStart < location, lastStart < text.length {
            let lineRange = text.lineRange(for: NSRange(location: lastStart, length: 0))
            let line = text.substring(with: Self.contentRange(of: lineRange, in: text))
            let next = MarkdownLineLexer.state(after: line, startingIn: lineStates[lineStates.count - 1], isFirstLine: lastStart == 0)
            lineStarts.append(NSMaxRange(lineRange))
            lineStates.append(next)
        }
        let index = cachedLineIndex(containing: location)
        return lineStarts[index] == location ? lineStates[index] : .normal
    }

    /// Extends the cache with the line after one just colored. Coloring starts at a cached line, so a start past the
    /// cache's last one is always the next line, and the cache stays contiguous.
    private func record(lineStart: Int, state: MarkdownLineLexer.State, length: Int) {
        guard lineStart < length, let last = lineStarts.last, lineStart > last else {
            return
        }
        lineStarts.append(lineStart)
        lineStates.append(state)
    }

    private func cachedLineIndex(containing location: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= location {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    /// `lineRange` without its line ending.
    private static func contentRange(of lineRange: NSRange, in text: NSString) -> NSRange {
        var end = NSMaxRange(lineRange)
        while end > lineRange.location {
            let unit = text.character(at: end - 1)
            guard unit == 0x0A || unit == 0x0D else {
                break
            }
            end -= 1
        }
        return NSRange(location: lineRange.location, length: end - lineRange.location)
    }
}
