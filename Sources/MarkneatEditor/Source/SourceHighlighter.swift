import AppKit
import MarkneatKit

/// Colors the lines on screen with `MarkdownLineLexer`, as temporary attributes, which never touch the text or its undo.
///
/// Lines carry state (inside a fence, inside front matter), so where the state changes is cached from the top down as
/// far as anything was colored or jumped to. Text loaded whole is read for its changes at once, from its UTF-8
/// (`seed(_:)`); after an edit truncates the cache at its line, the way down to a far line reads the text view's text,
/// skipping every line that can't change the state (`MarkdownLineLexer.fenceRun(changing:)`).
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
    /// Where lines start in a new state, from the top down: every line starting at or before `scannedTo` starts in the
    /// state of the last change at or above it.
    private var changes = [MarkdownLineLexer.StateChange(start: 0, state: .normal)]
    /// A line start, or the text's end, as far down as the lines' states are known.
    private var scannedTo = 0
    /// The lines colored since the last edit or theme change.
    private var colored: NSRange?

    init(textView: NSTextView, theme: SourceTheme) {
        self.textView = textView
        self.theme = theme
    }

    /// Forgets every line state after the line before the one holding `location`, in the text as edited: lines above
    /// decide the state a line starts in, and an edit at a line's start can change the line ending before it (the line
    /// feed of a CRLF), which decides where that line ends.
    func invalidate(from location: Int) {
        let text = (textView?.textStorage?.string ?? "") as NSString
        var lineStart = text.lineRange(for: NSRange(location: min(max(location, 0), text.length), length: 0)).location
        if lineStart > 0 {
            lineStart = text.lineRange(for: NSRange(location: lineStart - 1, length: 0)).location
        }
        changes.removeSubrange((changeIndex(containing: lineStart) + 1)...)
        scannedTo = min(scannedTo, lineStart)
        colored = nil
    }

    func invalidateAll() {
        changes = [MarkdownLineLexer.StateChange(start: 0, state: .normal)]
        scannedTo = 0
        colored = nil
    }

    /// Takes every line's state from `text`, just loaded whole into the text view: reading a large file's text back out
    /// of the view costs far more than reading the string it was loaded from.
    func seed(_ text: String) {
        changes = MarkdownLineLexer.stateChanges(in: text)
        scannedTo = textView?.textStorage?.length ?? 0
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

    /// The state the line starting at `location` begins in, scanning down from as far as is known.
    private func state(at location: Int, in text: NSString) -> MarkdownLineLexer.State {
        if location > scannedTo {
            scan(to: min(location, text.length), in: text)
        }
        return changes[changeIndex(containing: location)].state
    }

    /// Reads the lines from `scannedTo` down to the line starting at `end`, past every line that can't change the state.
    private func scan(to end: Int, in text: NSString) {
        var lineStart = scannedTo
        var state = changes[changes.count - 1].state
        while lineStart < end {
            if lineStart > 0, let run = MarkdownLineLexer.fenceRun(changing: state) {
                guard let next = Self.lineStart(holding: run, from: lineStart, before: end, in: text) else {
                    lineStart = end
                    break
                }
                lineStart = next
            }
            let lineRange = text.lineRange(for: NSRange(location: lineStart, length: 0))
            let line = Self.units(of: Self.contentRange(of: lineRange, in: text), in: text)
            let next = MarkdownLineLexer.state(after: line, startingIn: state, isFirstLine: lineStart == 0)
            lineStart = NSMaxRange(lineRange)
            if next != state {
                changes.append(MarkdownLineLexer.StateChange(start: lineStart, state: next))
                state = next
            }
        }
        scannedTo = max(scannedTo, lineStart)
    }

    /// The start of the first line from the one at `start` that holds a run of `run.length` of one of `run.characters`
    /// before `end`, read straight from the text a chunk at a time: a large file's way down to its end is mostly this.
    /// Lines end where `NSString.lineRange(for:)` ends them.
    private static func lineStart(holding run: (characters: [UInt16], length: Int), from start: Int, before end: Int, in text: NSString) -> Int? {
        // No larger than what's to read: a line or two, as often as not (an edit re-reads the line above it).
        let chunk = min(65_536, max(end - start, 0))
        var buffer = [UInt16](repeating: 0, count: chunk)
        var lineStart = start
        var runCharacter: UInt16 = 0
        var runLength = 0
        var location = start
        while location < end {
            let count = min(chunk, end - location)
            text.getCharacters(&buffer, range: NSRange(location: location, length: count))
            let found: Int? = buffer.withUnsafeBufferPointer { units in
                for offset in 0..<count {
                    let unit = units[offset]
                    switch unit {
                    case 0x0A, 0x0D, 0x85, 0x2028, 0x2029:
                        lineStart = location + offset + 1
                        runLength = 0
                    case _ where run.characters.contains(unit):
                        runLength = unit == runCharacter ? runLength + 1 : 1
                        runCharacter = unit
                        if runLength >= run.length {
                            return lineStart
                        }
                    default:
                        runLength = 0
                    }
                }
                return nil
            }
            if let found {
                return found
            }
            location += count
        }
        return nil
    }

    /// Notes the state of the line after one just colored. Coloring starts at or above `scannedTo` and goes line by line,
    /// so a start past it is the line right after it, and the cache stays contiguous.
    private func record(lineStart: Int, state: MarkdownLineLexer.State, length: Int) {
        guard lineStart < length, lineStart > scannedTo else {
            return
        }
        if state != changes[changes.count - 1].state {
            changes.append(MarkdownLineLexer.StateChange(start: lineStart, state: state))
        }
        scannedTo = lineStart
    }

    /// The last change at or above `location`.
    private func changeIndex(containing location: Int) -> Int {
        var low = 0
        var high = changes.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if changes[middle].start <= location {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    private static func units(of range: NSRange, in text: NSString) -> [UInt16] {
        var units = [UInt16](repeating: 0, count: range.length)
        text.getCharacters(&units, range: range)
        return units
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
