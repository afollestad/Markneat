import AppKit
import MarkneatKit

/// Colors the lines on screen with `MarkdownLineLexer`, as temporary attributes, which never touch the text or its undo.
///
/// Lines carry state (inside a fence, inside front matter), so where the state changes is cached from the top down as
/// far as anything was colored or jumped to. Text loaded whole is read for its changes at once, from its UTF-8
/// (`seed(_:)`); after an edit truncates the cache at its line, the way down to a far line reads the text view's text,
/// skipping every line that can't change the state (`MarkdownLineLexer.fenceRun(changing:)`), only until it comes back
/// into step with the states from before the edit (`Tail`), which it goes on from.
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
    /// The states known from before the last edits, past them.
    private var tail: Tail?
    /// The last line `proseRuns(in:of:)` read, and its runs that aren't prose, until the next edit or load.
    var lexedLine: (range: NSRange, others: [NSRange])?
    /// Counts the edits to the text, and its loads, so a check of it made before one isn't shown after it
    /// (`SourceTextView.recheckShownSpelling()`).
    private(set) var edits = 0

    init(textView: NSTextView, theme: SourceTheme) {
        self.textView = textView
        self.theme = theme
    }

    /// Forgets every line state after the line before the one holding `edited`'s start, in the text as edited: lines
    /// above decide the state a line starts in, and an edit at a line's start can change the line ending before it (the
    /// line feed of a CRLF), which decides where that line ends. What was known past `edited`, which the edit changed in
    /// length by `delta`, is kept aside as the tail a scan can come back into step with.
    func invalidate(_ edited: NSRange, changeInLength delta: Int) {
        let text = (textView?.textStorage?.string ?? "") as NSString
        var lineStart = text.lineRange(for: NSRange(location: min(max(edited.location, 0), text.length), length: 0)).location
        if lineStart > 0 {
            lineStart = text.lineRange(for: NSRange(location: lineStart - 1, length: 0)).location
        }
        tail = Self.tail(past: edited, changeInLength: delta, changes: &changes, scannedTo: scannedTo, tail: tail)
        changes.removeSubrange((changeIndex(containing: lineStart) + 1)...)
        scannedTo = min(scannedTo, lineStart)
        colored = nil
        lexedLine = nil
        edits += 1
    }

    func invalidateAll() {
        changes = [MarkdownLineLexer.StateChange(start: 0, state: .normal)]
        scannedTo = 0
        tail = nil
        colored = nil
        lexedLine = nil
        edits += 1
    }

    /// What's known past `edited` once it's made, in the text as edited: the states scanned down past it, going on into
    /// an earlier edit's tail where they reach it in step with it; otherwise that tail, moved along when this edit is
    /// above where it begins. Lines past an edit read as they did, so a line starting in the state they started in
    /// before goes on as it did. Nothing here copies more than the states on the shorter side of the edit: a keystroke
    /// in a file of many fences would otherwise copy all of them.
    ///
    /// `changes` are the states scanned down as far as `scannedTo`, and `tail` an earlier edit's, both in the text before
    /// this edit; `changes` may be cut to the states at or above the edit's end, the rest taken by the tail.
    static func tail(
        past edited: NSRange,
        changeInLength delta: Int,
        changes: inout [MarkdownLineLexer.StateChange],
        scannedTo: Int,
        tail: Tail?
    ) -> Tail? {
        let end = NSMaxRange(edited)
        let oldEnd = end - delta
        if scannedTo > oldEnd {
            let kept = changeIndex(containing: oldEnd, in: changes)
            let carried = MarkdownLineLexer.StateChange(start: end, state: changes[kept].state)
            let scannedState = changes[changes.count - 1].state
            var segments = [TailSegment([carried])]
            if kept + 1 < changes.count {
                // The states on the shorter side of the edit are copied: below it into the tail, or above it into a new
                // `changes`, the tail taking the array.
                if changes.count - kept - 1 <= kept + 1 {
                    segments.append(TailSegment(Array(changes[(kept + 1)...]), offset: delta))
                } else {
                    let all = changes
                    changes = Array(all[...kept])
                    segments.append(TailSegment(all, from: kept + 1, offset: delta))
                }
            }
            // Back in step where they meet, the tail's states go on from the scanned ones.
            guard let tail, tail.from <= scannedTo, tail.knownTo > scannedTo, tail.state(at: scannedTo) == scannedState else {
                return Tail(segments, from: end + 1, knownTo: scannedTo + delta)
            }
            return Tail(segments + tail.segments(after: scannedTo, movedBy: delta), from: end + 1, knownTo: tail.knownTo + delta)
        }
        guard let tail else {
            return nil
        }
        if oldEnd < tail.from {
            return tail.moved(by: delta)
        }
        guard tail.knownTo > oldEnd else {
            return nil
        }
        let carried = MarkdownLineLexer.StateChange(start: end, state: tail.state(at: oldEnd))
        return Tail([TailSegment([carried])] + tail.segments(after: oldEnd, movedBy: delta), from: end + 1, knownTo: tail.knownTo + delta)
    }

    /// Takes every line's state from `text`, just loaded whole into the text view: reading a large file's text back out
    /// of the view costs far more than reading the string it was loaded from.
    func seed(_ text: String) {
        changes = MarkdownLineLexer.stateChanges(in: text)
        scannedTo = textView?.textStorage?.length ?? 0
        tail = nil
        colored = nil
        lexedLine = nil
        edits += 1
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

    /// Colors every line in `range`, which starts and ends on line boundaries, and takes spelling marks off what isn't
    /// prose (`SourceHighlighter+Spelling.swift`).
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
                // AppKit keeps the marks it finds already there, on what an edit made code or a link; and marks a check
                // made with checking off (Check Document Now) go too.
                if !Self.isProse(token.kind) {
                    layoutManager.removeTemporaryAttribute(.spellingState, forCharacterRange: tokenRange)
                }
            }
            state = result.next
            location = NSMaxRange(lineRange)
            record(lineStart: location, state: state, length: text.length)
        }
    }

    /// The state the line starting at `location` begins in, scanning down from as far as is known.
    func state(at location: Int, in text: NSString) -> MarkdownLineLexer.State {
        if location > scannedTo {
            scan(to: min(location, text.length), in: text)
        }
        return changes[changeIndex(containing: location)].state
    }

    /// Reads the lines from `scannedTo` down to the line starting at `end`, past every line that can't change the state.
    private func scan(to end: Int, in text: NSString) {
        var lineStart = scannedTo
        var state = changes[changes.count - 1].state
        // The first line start where the tail may take over, found once: finding it reads the edited line, however long,
        // and the scan meets every fence above and below it.
        let rejoin = tail.flatMap { lineStart < $0.from ? Self.lineStart(atOrAfter: $0.from, in: text) : nil }
        while lineStart < end {
            if rejoinTail(at: lineStart, in: state, upTo: end) {
                lineStart = scannedTo
                state = changes[changes.count - 1].state
                continue
            }
            if lineStart > 0, let run = MarkdownLineLexer.fenceRun(changing: state) {
                // Lines that can't change the state, down to where the tail may take over.
                if let tail, let rejoin, rejoin > lineStart,
                   rejoin <= min(end, tail.knownTo), tail.state(at: rejoin) == state,
                   Self.lineStart(holding: run, from: lineStart, before: rejoin, in: text) == nil {
                    lineStart = rejoin
                    continue
                }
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

    /// Whether the line at `lineStart`, starting in `state`, is back in step with the tail, whose states then follow it:
    /// they're taken as far as the scan reaches, `end`, and the tail kept for the rest, so a short scroll after an edit
    /// copies no more states than it passes. A tail the scan has passed without that is dropped.
    private func rejoinTail(at lineStart: Int, in state: MarkdownLineLexer.State, upTo end: Int) -> Bool {
        guard let tail, lineStart >= tail.from else {
            return false
        }
        guard lineStart <= tail.knownTo else {
            self.tail = nil
            return false
        }
        guard tail.state(at: lineStart) == state else {
            return false
        }
        let reach = min(max(end, lineStart), tail.knownTo)
        tail.forEachChange(after: lineStart, through: reach) { change in
            if change.state != changes[changes.count - 1].state {
                changes.append(change)
            }
        }
        scannedTo = reach
        if reach == tail.knownTo {
            self.tail = nil
        }
        return true
    }

    /// The first line start at or after `location`.
    private static func lineStart(atOrAfter location: Int, in text: NSString) -> Int {
        guard location > 0, location <= text.length else {
            return min(max(location, 0), text.length)
        }
        return NSMaxRange(text.lineRange(for: NSRange(location: location - 1, length: 0)))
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
        Self.changeIndex(containing: location, in: changes)
    }

    /// The last of `changes` at or above `location`, or the first.
    fileprivate static func changeIndex(containing location: Int, in changes: [MarkdownLineLexer.StateChange]) -> Int {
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
    static func contentRange(of lineRange: NSRange, in text: NSString) -> NSRange {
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

extension SourceHighlighter {
    /// Changes `base[range]`, each `offset` along: part of a `Tail`, never empty, and in order across its segments.
    struct TailSegment {
        let base: [MarkdownLineLexer.StateChange]
        var range: Range<Int>
        var offset: Int

        init(_ base: [MarkdownLineLexer.StateChange], from start: Int = 0, offset: Int = 0) {
            self.base = base
            range = start..<base.count
            self.offset = offset
        }

        var first: MarkdownLineLexer.StateChange { base[range.lowerBound].moved(by: offset) }
        var last: MarkdownLineLexer.StateChange { base[range.upperBound - 1].moved(by: offset) }

        /// The first index in `range` whose change starts after `location`.
        func index(after location: Int) -> Int {
            var low = range.lowerBound
            var high = range.upperBound
            while low < high {
                let middle = (low + high) / 2
                if base[middle].start + offset <= location {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }
    }

    /// The line states known from before an edit, past it, in the text as edited (`SourceHighlighter.invalidate`), down to
    /// `knownTo`: a line starting at or after `from`, past the edit's last character, in the state they give it reads as it
    /// did, and so does every line after it. They're held as segments of earlier arrays, each read in place at an offset,
    /// so an edit copies only a few states however many there are.
    struct Tail {
        /// Segments of fewer changes than this are joined into one, so a run of edits, each adding a few, keeps few.
        static let smallSegment = 128

        private(set) var segments: [TailSegment]
        var from: Int
        var knownTo: Int

        /// `segments`, opening with the state carried into the edit's end, with small neighbors joined.
        init(_ segments: [TailSegment], from: Int, knownTo: Int) {
            var joined: [TailSegment] = []
            for segment in segments where !segment.range.isEmpty {
                if let previous = joined.last, previous.range.count < Self.smallSegment, segment.range.count < Self.smallSegment {
                    let changes = previous.base[previous.range].map { $0.moved(by: previous.offset) }
                        + segment.base[segment.range].map { $0.moved(by: segment.offset) }
                    joined[joined.count - 1] = TailSegment(changes)
                } else {
                    joined.append(segment)
                }
            }
            self.segments = joined
            self.from = from
            self.knownTo = knownTo
        }

        func state(at location: Int) -> MarkdownLineLexer.State {
            // The last segment starting at or above `location`, then its last change at or above it.
            var low = 0
            var high = segments.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if segments[middle].first.start <= location {
                    low = middle
                } else {
                    high = middle - 1
                }
            }
            let segment = segments[low]
            return segment.base[max(segment.index(after: location) - 1, segment.range.lowerBound)].state
        }

        /// The segments holding the changes after `location`, each `delta` further along.
        func segments(after location: Int, movedBy delta: Int) -> [TailSegment] {
            segments.compactMap { segment in
                var segment = segment
                segment.range = segment.index(after: location)..<segment.range.upperBound
                segment.offset += delta
                return segment.range.isEmpty ? nil : segment
            }
        }

        /// Hands `body` the changes after `location`, and at or above `limit`, in order.
        func forEachChange(after location: Int, through limit: Int = .max, _ body: (MarkdownLineLexer.StateChange) -> Void) {
            for segment in segments(after: location, movedBy: 0) {
                for change in segment.base[segment.range] {
                    let moved = change.moved(by: segment.offset)
                    guard moved.start <= limit else {
                        return
                    }
                    body(moved)
                }
            }
        }

        /// This tail after an edit above `from` that changed the text's length by `delta`.
        func moved(by delta: Int) -> Tail {
            Tail(segments(after: .min, movedBy: delta), from: from + delta, knownTo: knownTo + delta)
        }
    }
}

private extension MarkdownLineLexer.StateChange {
    func moved(by delta: Int) -> Self {
        Self(start: start + delta, state: state)
    }
}
