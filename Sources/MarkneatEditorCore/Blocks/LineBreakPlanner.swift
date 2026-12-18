import MarkneatKit
import Synchronization

/// Where the lines of a block's text may break (`BlockLineBreaks`): anywhere TextKit would before `balancedFrom`, and
/// from there on only at `breaks`.
nonisolated package struct LineBreakPlan: Equatable, Sendable {
    /// Where the stretch whose lines are balanced starts: past the text's last hard line break.
    package let balancedFrom: Int
    /// Where each of the stretch's lines after its first starts, in UTF-16 units, ascending.
    package let breaks: [Int]

    package func allowsBreak(before index: Int) -> Bool {
        guard index >= balancedFrom else {
            return true
        }
        var low = 0
        var high = breaks.count
        while low < high {
            let middle = (low + high) / 2
            if breaks[middle] < index {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < breaks.count && breaks[low] == index
    }
}

/// Plans where a text's lines break after its last hard line break so that each, its last too, comes out as near full
/// as the others: the sum of the squares of what each falls short of the width is least. A paragraph's segment
/// (`RenderedBlock.balancesLines`) then ends on a full line, where the next segment's view carries on, not a short one
/// in mid-sentence.
nonisolated package enum LineBreakPlanner {
    /// The plan for `text` laid out `width` points wide, or `nil` where its lines can't all break after a space within the
    /// width, or only leaving one ragged where TextKit's own wrapping would leave none, and so break as TextKit would; text
    /// with a tab too, whose width depends on where its line starts, and text in a script `unplannable` names. Plans are
    /// kept for their text and width, so a view mounting a segment measured off the main actor takes its plan ready.
    package static func plan(for text: NSAttributedString, width: CGFloat) -> LineBreakPlan? {
        let key = Key(text, width: width)
        if let kept = typed.withLock({ $0.byKey[key] }) ?? planned.withLock({ $0.byKey[key] }) {
            return kept
        }
        let plan = fresh(key.text, width: width)
        planned.withLock { $0.keep(plan, for: key) }
        return plan
    }

    /// Keeps `plan`, made for `text` as edited, for that text: shown afresh, as when scrolled back to or after undoing a
    /// later edit, it lays out as it was typed. No plan doesn't replace one: text an edit since undone left unplanned, as
    /// a tab typed then deleted, shows balanced again.
    package static func keep(_ plan: LineBreakPlan?, for text: NSAttributedString, width: CGFloat) {
        let key = Key(text, width: width)
        if plan == nil, planned.withLock({ $0.byKey[key] ?? nil }) != nil {
            return
        }
        typed.withLock { typed in
            if plan != nil || typed.byKey[key] ?? nil == nil {
                typed.keep(plan, for: key)
            }
        }
    }

    /// `plan` for `text`, `width` points wide, after an edit made the characters at `edited` what they are and moved those
    /// after them by `delta`, or `nil` where the text can no longer be planned. Within the stretch it balanced, only lines
    /// from the edited one on move, unless, near the text's end, they'd leave a short line that balancing the few lines
    /// above it too leaves fuller.
    package static func replanning(
        _ plan: LineBreakPlan,
        width: CGFloat,
        edited: NSRange,
        changeInLength delta: Int,
        in text: NSAttributedString
    ) -> LineBreakPlan? {
        let balancedFrom = hardBreakEnd(of: text.string as NSString)
        if NSMaxRange(edited) < balancedFrom, balancedFrom == plan.balancedFrom + delta {
            return LineBreakPlan(balancedFrom: balancedFrom, breaks: plan.breaks.map { $0 + delta })
        }
        guard edited.location > balancedFrom, balancedFrom == plan.balancedFrom else {
            return fresh(text, width: width)
        }
        // An edit at a line's start belongs to the line above: it can leave that start no longer a word's.
        let above = Array(plan.breaks.prefix { $0 < edited.location })
        // Far from the end, only lines up to a break a few lines on, which with every line after it stays where it was:
        // laying out the rest of the text to balance it again would slow each keystroke.
        let after = plan.breaks.filter { $0 > NSMaxRange(edited) - delta }.map { $0 + delta }
        for window in [replannedLines, replannedLines * 2] where after.count > window {
            if let words = Words(text, from: above.last ?? balancedFrom, to: after[window - 1], width: width),
               let lines = words.lines(from: 0), lines.fullness >= 1 {
                return LineBreakPlan(balancedFrom: balancedFrom, breaks: above + words.offsets(lines.starts) + after[(window - 1)...])
            }
        }
        let kept = Array(above.dropLast(rebalancedLines))
        guard let words = Words(text, from: kept.last ?? balancedFrom, width: width) else {
            return nil
        }
        guard let line = words.index(of: above.last ?? balancedFrom), let lines = words.lines(from: line) else {
            return nil
        }
        // Near the end, where too few lines follow the edit to spread a shortfall over.
        if lines.starts.count <= rebalancedLines, lines.fullness < 1, let wider = words.lines(from: 0),
           wider.fullness > lines.fullness {
            return LineBreakPlan(balancedFrom: balancedFrom, breaks: kept + words.offsets(wider.starts))
        }
        return LineBreakPlan(balancedFrom: balancedFrom, breaks: above + words.offsets(lines.starts))
    }

    /// How near the text's end an edit may balance lines above its own again, and how many.
    package static let rebalancedLines = 8

    /// How many lines from an edited one on are balanced again, before those after keep their breaks; twice as many
    /// where they can't all come out full.
    private static let replannedLines = 6

    /// How full of the width a plan's last line is, at least, for its lines to count as full.
    package static let shortLine: CGFloat = 0.75

    /// How full of the width each of a plan's other lines is, at least, for its lines to count as full, and for a plan to
    /// be used at all where TextKit's own wrapping would leave none emptier.
    package static let raggedLine: CGFloat = 0.7

    /// Plans made as text was edited, apart from those made afresh, which measuring a huge paragraph makes thousands of.
    private static let typed = Mutex(Plans())
    private static let planned = Mutex(Plans())

    /// The plan for `text`, balanced from its last hard line break.
    private static func fresh(_ text: NSAttributedString, width: CGFloat) -> LineBreakPlan? {
        let balancedFrom = hardBreakEnd(of: text.string as NSString)
        return Words(text, from: balancedFrom, width: width).flatMap { words in
            words.lines(from: 0).flatMap {
                $0.leastFill >= raggedLine || words.wrappedLeastFill < raggedLine
                    ? LineBreakPlan(balancedFrom: balancedFrom, breaks: words.offsets($0.starts)) : nil
            }
        }
    }

    /// Where the text after its last hard line break starts.
    private static func hardBreakEnd(of string: NSString) -> Int {
        let found = string.rangeOfCharacter(from: hardBreaks, options: .backwards)
        return found.location == NSNotFound ? 0 : NSMaxRange(found)
    }

    private static let hardBreaks = CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}")

    /// Right-to-left scripts and the marks that turn text right to left, where a word starts at its right edge, so a
    /// line it starts would be measured short of its width; and scripts TextKit breaks between characters, not only at
    /// spaces, whose lines would come out ragged held to them.
    private static let unplannable: CharacterSet = {
        var set = CharacterSet(charactersIn: "\u{200F}\u{202B}\u{202E}\u{2067}")
        let scripts: [ClosedRange<Unicode.Scalar>] = [
            "\u{0590}"..."\u{08FF}", "\u{FB1D}"..."\u{FDFF}", "\u{FE70}"..."\u{FEFF}", "\u{10800}"..."\u{10FFF}", "\u{1E800}"..."\u{1EFFF}",
            // Thai, Lao, Myanmar, Khmer; CJK, kana, and their full-width forms. Not Hangul, its jamo either, as an input method
            // shows them: Korean sets spaces between words.
            "\u{0E00}"..."\u{0EFF}", "\u{1000}"..."\u{109F}", "\u{1780}"..."\u{17FF}",
            "\u{2E80}"..."\u{312F}", "\u{3190}"..."\u{9FFF}", "\u{F900}"..."\u{FAFF}", "\u{FF00}"..."\u{FF9F}", "\u{FFE0}"..."\u{FFEF}",
            "\u{20000}"..."\u{3FFFF}"
        ]
        for range in scripts {
            set.insert(charactersIn: range)
        }
        return set
    }()

    /// The words of a text from a line's start to `end` or its own, laid out on one unwrapped line, for lines `width` points wide.
    private struct Words {
        /// Where each word starts after a space, then the text's end.
        let starts: [Int]
        /// How far along the line each of `starts` begins, and where a line ending before it would end, short of the
        /// spaces ahead of it.
        let lefts: [CGFloat]
        let rights: [CGFloat]
        let width: CGFloat
        /// How full TextKit's own wrapping, breaking within words too as after a hyphen or a URL's slash, would leave its
        /// emptiest line but the last.
        let wrappedLeastFill: CGFloat

        /// `nil` where the text from `start` holds no words, a tab, or text in a script `unplannable` names, or its words
        /// don't run left to right.
        init?(_ text: NSAttributedString, from start: Int, to end: Int? = nil, width: CGFloat) {
            let string = text.string as NSString
            let length = end ?? string.length
            let stretch = NSRange(location: start, length: length - start)
            guard stretch.length > 0, string.range(of: "\t", range: stretch).location == NSNotFound,
                  string.rangeOfCharacter(from: unplannable, options: [], range: stretch).location == NSNotFound else {
                return nil
            }
            // TextKit asks about breaking before each word, but breaks only where Unicode's line breaking allows: not
            // before `!` set off by a space, as French sets it, nor after `(`.
            var breaks = [start]
            let range = CFRange(location: start, length: length - start)
            let tokenizer = CFStringTokenizerCreate(nil, string, range, kCFStringTokenizerUnitLineBreak, nil)
            while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
                let index = CFStringTokenizerGetCurrentTokenRange(tokenizer).location
                if index > start, string.character(at: index) != space {
                    breaks.append(index)
                }
            }
            breaks.append(length)
            guard let (allLefts, allRights) = positions(of: breaks, in: text, string, stretch: stretch) else {
                return nil
            }
            let words = breaks.indices.filter { $0 == 0 || $0 == breaks.count - 1 || string.character(at: breaks[$0] - 1) == space }
            self.starts = words.map { breaks[$0] }
            self.lefts = words.map { allLefts[$0] }
            self.rights = words.map { allRights[$0] }
            self.width = width
            self.wrappedLeastFill = Self.leastFill(wrapping: allLefts, allRights, width: width)
        }

        /// The emptiest line but the last of lines broken as late as they fit, at breaks `lefts` and `rights` describe.
        private static func leastFill(wrapping lefts: [CGFloat], _ rights: [CGFloat], width: CGFloat) -> CGFloat {
            let last = rights.count - 1
            var (least, line) = (CGFloat(1), 0)
            while line < last {
                var end = line + 1
                while end < last, rights[end + 1] - lefts[line] <= width {
                    end += 1
                }
                if end == last, rights[last] - lefts[line] <= width {
                    break
                }
                least = min(least, (rights[end] - lefts[line]) / width)
                line = end
            }
            return least
        }

        func index(of offset: Int) -> Int? {
            starts.firstIndex(of: offset)
        }

        func offsets(_ words: [Int]) -> [Int] {
            words.map { starts[$0] }
        }

        /// How long the line from word `first` to word `end` is. Each falls short of the width by at least half a point, which
        /// TextKit's own wrapping then never undercuts.
        private func length(from first: Int, to end: Int) -> CGFloat? {
            let length = rights[end] - lefts[first]
            return length <= width - 0.5 ? length : nil
        }

        /// The lines from word `first` to the end with the least sum of squared shortfalls.
        func lines(from first: Int) -> Lines? {
            let last = starts.count - 1
            var costs = [Double](repeating: .infinity, count: starts.count)
            var previous = [Int](repeating: first, count: starts.count)
            costs[first] = 0
            for end in (first + 1)...last {
                var start = end - 1
                while start >= first, let length = length(from: start, to: end) {
                    let shortfall = Double(width - length)
                    if costs[start] + shortfall * shortfall < costs[end] {
                        costs[end] = costs[start] + shortfall * shortfall
                        previous[end] = start
                    }
                    start -= 1
                }
            }
            guard costs[last].isFinite else {
                return nil
            }
            var lines: [Int] = []
            var leastFill: CGFloat = 1
            var line = previous[last]
            while line > first {
                lines.append(line)
                leastFill = min(leastFill, (rights[line] - lefts[previous[line]]) / width)
                line = previous[line]
            }
            return Lines(starts: lines.reversed(), lastFill: (rights[last] - lefts[previous[last]]) / width, leastFill: leastFill)
        }
    }

    /// Where each of some lines after the first starts, by word, how full the last is, and how full the emptiest other.
    private struct Lines {
        let starts: [Int]
        let lastFill: CGFloat
        let leastFill: CGFloat

        /// How full the emptiest line is for its place, 1 or more where all are full.
        var fullness: CGFloat {
            min(lastFill / shortLine, leastFill / raggedLine)
        }
    }

    /// How far along one unwrapped line each of `starts` (where lines may break, then the end) begins, and where the line
    /// before it would end, short of the spaces ahead of it; `nil` where words don't run left to right.
    private static func positions(
        of starts: [Int],
        in text: NSAttributedString,
        _ string: NSString,
        stretch: NSRange
    ) -> (lefts: [CGFloat], rights: [CGFloat])? {
        // Read once from the line's runs: `CTLineGetOffsetForStringIndex` walks the line on every call.
        let line = CTLineCreateWithAttributedString(text.attributedSubstring(from: stretch))
        var offsets = [CGFloat](repeating: .infinity, count: stretch.length + 1)
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var indices = [CFIndex](repeating: 0, count: count)
            var points = [CGPoint](repeating: .zero, count: count)
            CTRunGetStringIndices(run, CFRange(), &indices)
            CTRunGetPositions(run, CFRange(), &points)
            for (index, point) in zip(indices, points) {
                offsets[index] = min(offsets[index], point.x)
            }
        }
        offsets[stretch.length] = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        func position(_ index: Int) -> CGFloat {
            offsets[index - stretch.location]
        }
        // Not its first character's: a vowel sign written before its consonant, as in Hindi's कि, is drawn left of it.
        func leftmost(_ word: Int) -> CGFloat {
            let end = word + 1 < starts.count ? starts[word + 1] : NSMaxRange(stretch)
            return offsets[(starts[word] - stretch.location)..<(end - stretch.location)].min() ?? position(starts[word])
        }
        var lefts = [leftmost(0)]
        var rights = [lefts[0]]
        for word in 1..<starts.count {
            var end = starts[word]
            while end > starts[word - 1], string.character(at: end - 1) == space {
                end -= 1
            }
            let right = position(end)
            let left = word < starts.count - 1 ? leftmost(word) : right
            guard left.isFinite, right >= lefts[word - 1], left >= right else {
                return nil
            }
            lefts.append(left)
            rights.append(right)
        }
        return (lefts, rights)
    }

    private static let space = unichar(0x20)

    /// Plans by text and width, `nil` for text that can't be planned; the oldest kept dropped first.
    private struct Plans {
        private(set) var byKey: [Key: LineBreakPlan?] = [:]
        private var order: [Key] = []
        private var oldest = 0

        mutating func keep(_ plan: LineBreakPlan?, for key: Key) {
            guard byKey.updateValue(plan, forKey: key) == nil else {
                return
            }
            order.append(key)
            if byKey.count > 2_048 {
                byKey.removeValue(forKey: order[oldest])
                oldest += 1
            }
            if oldest >= 2_048 {
                order.removeFirst(oldest)
                oldest = 0
            }
        }
    }

    /// A text, copied, so immutable, and a width.
    private struct Key: Hashable, @unchecked Sendable {
        fileprivate let text: NSAttributedString
        fileprivate let width: CGFloat

        fileprivate init(_ text: NSAttributedString, width: CGFloat) {
            self.text = NSAttributedString(attributedString: text)
            self.width = width
        }
    }
}
