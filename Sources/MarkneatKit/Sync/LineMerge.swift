import Foundation

/// A three-way merge of text by lines (diff3): what each side changed from their common base, taken together, as long
/// as no two changes touch the same or adjacent lines. Two Macs editing different parts of a note both keep their edits;
/// edits to the same lines can't be merged, so the caller keeps both versions instead.
enum LineMerge {
    /// How many lines two versions may differ by before the diff gives up and the merge fails: a diff's cost grows with
    /// the product of the text's length and its changes, and versions that far apart are better kept both.
    static let maximumDifference = 4_000

    /// `ours` and `theirs` merged over `base`, or `nil` when their changes overlap.
    static func merge(base: String, ours: String, theirs: String) -> String? {
        if ours == theirs || theirs == base {
            return ours
        }
        if ours == base {
            return theirs
        }
        let texts = NumberedLines(base: base, ours: ours, theirs: theirs)
        guard let toOurs = matches(texts.base, texts.ours), let toTheirs = matches(texts.base, texts.theirs) else {
            return nil
        }
        var merged: [Substring] = []
        var position = Position(base: 0, ours: 0, theirs: 0)
        while true {
            // The next base line both sides kept, at or after where each side stands, or the end.
            var stable = position.base
            while stable < texts.base.count, toOurs[stable] == nil || toTheirs[stable] == nil {
                stable += 1
            }
            let isEnd = stable == texts.base.count
            let end = isEnd
                ? Position(base: texts.base.count, ours: texts.ours.count, theirs: texts.theirs.count)
                : Position(base: stable, ours: toOurs[stable] ?? 0, theirs: toTheirs[stable] ?? 0)
            guard let chunk = texts.resolve(from: position, to: end) else {
                return nil
            }
            merged += chunk
            guard !isEnd else {
                break
            }
            merged.append(texts.baseLines[stable])
            position = Position(base: end.base + 1, ours: end.ours + 1, theirs: end.theirs + 1)
        }
        return merged.joined()
    }

    /// Where the merge stands in each version, by line.
    struct Position {
        let base: Int
        let ours: Int
        let theirs: Int
    }

    /// The three versions' lines, and each line as a number shared by every equal line, so comparing is cheap.
    private struct NumberedLines {
        let baseLines: [Substring]
        let oursLines: [Substring]
        let theirsLines: [Substring]
        let base: [Int]
        let ours: [Int]
        let theirs: [Int]

        init(base: String, ours: String, theirs: String) {
            baseLines = LineMerge.lines(of: base)
            oursLines = LineMerge.lines(of: ours)
            theirsLines = LineMerge.lines(of: theirs)
            var table: [Substring: Int] = [:]
            self.base = LineMerge.numbered(baseLines, in: &table)
            self.ours = LineMerge.numbered(oursLines, in: &table)
            self.theirs = LineMerge.numbered(theirsLines, in: &table)
        }

        /// The lines between two stable lines: whichever side changed them, or either when both made the same change;
        /// `nil` when both changed them differently.
        func resolve(from start: Position, to end: Position) -> ArraySlice<Substring>? {
            let original = base[start.base..<end.base]
            let mine = ours[start.ours..<end.ours]
            let other = theirs[start.theirs..<end.theirs]
            if mine.elementsEqual(original) {
                return theirsLines[start.theirs..<end.theirs]
            }
            if other.elementsEqual(original) || mine.elementsEqual(other) {
                return oursLines[start.ours..<end.ours]
            }
            return nil
        }
    }

    /// How many lines `new` drops from `old` and adds, or `nil` past `maximumDifference`.
    static func difference(_ old: [Substring], _ new: [Substring]) -> Int? {
        // The lengths alone need more edits than that; checked before numbering a long text's lines.
        guard abs(old.count - new.count) <= maximumDifference else {
            return nil
        }
        var table: [Substring: Int] = [:]
        return MyersSearch(numbered(old, in: &table), numbered(new, in: &table), keepingTrace: false)?.edits
    }

    /// Each line as the number `table` gives every equal line, so comparing is cheap.
    private static func numbered<Line: Hashable>(_ lines: [Line], in table: inout [Line: Int]) -> [Int] {
        lines.map { line in
            if let number = table[line] {
                return number
            }
            table[line] = table.count
            return table.count - 1
        }
    }

    /// The lines of `text`, each with its line ending.
    static func lines(of text: String) -> [Substring] {
        var lines: [Substring] = []
        var start = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if character.isNewline {
                lines.append(text[start..<index])
                start = index
            }
        }
        if start < text.endIndex {
            lines.append(text[start...])
        }
        return lines
    }

    /// `matches(_:_:)` for lines not numbered yet, the ones both start with, then end with, paired first: the search could
    /// pair a blank line with any other.
    static func matches<Line: Hashable>(ofLines old: [Line], _ new: [Line]) -> [Int: Int]? {
        var table: [Line: Int] = [:]
        let (old, new) = (numbered(old, in: &table), numbered(new, in: &table))
        let before = zip(old, new).prefix { $0 == $1 }.count
        let after = zip(old[before...].reversed(), new[before...].reversed()).prefix { $0 == $1 }.count
        guard let between = matches(Array(old[before..<(old.count - after)]), Array(new[before..<(new.count - after)])) else {
            return nil
        }
        var pairs = Dictionary(uniqueKeysWithValues: between.map { ($0 + before, $1 + before) })
        for index in 0..<before {
            pairs[index] = index
        }
        for index in 1..<(after + 1) {
            pairs[old.count - index] = new.count - index
        }
        return pairs
    }

    /// For each line of `old`, the line of `new` it matches in a longest common subsequence (Myers' diff), or `nil` when
    /// the two differ by more than `maximumDifference` lines.
    static func matches(_ old: [Int], _ new: [Int]) -> [Int: Int]? {
        guard let search = MyersSearch(old, new) else {
            return nil
        }
        return search.matches()
    }

    /// Myers' greedy search for the shortest edit script: for each number of edits, the furthest point reached on each
    /// diagonal, kept per step when asked so the path can be walked back.
    private struct MyersSearch {
        let old: [Int]
        let new: [Int]
        let offset: Int
        /// The furthest `old` index on each diagonal before each step, unless only `edits` is wanted.
        var trace: [[Int]] = []
        /// How many lines the shortest edit script drops and adds.
        var edits = 0

        init?(_ old: [Int], _ new: [Int], keepingTrace: Bool = true) {
            self.old = old
            self.new = new
            let maximum = min(old.count + new.count, LineMerge.maximumDifference)
            // The lengths alone need more edits than that.
            guard abs(old.count - new.count) <= maximum else {
                return nil
            }
            offset = maximum + 1
            var frontier = [Int](repeating: 0, count: 2 * maximum + 3)
            for step in 0...maximum {
                if keepingTrace {
                    trace.append(frontier)
                }
                for diagonal in stride(from: -step, through: step, by: 2) {
                    var oldIndex = Self.goesDown(diagonal, step, frontier, offset)
                        ? frontier[offset + diagonal + 1]
                        : frontier[offset + diagonal - 1] + 1
                    var newIndex = oldIndex - diagonal
                    while oldIndex < old.count, newIndex < new.count, old[oldIndex] == new[newIndex] {
                        oldIndex += 1
                        newIndex += 1
                    }
                    frontier[offset + diagonal] = oldIndex
                    if oldIndex >= old.count, newIndex >= new.count {
                        edits = step
                        return
                    }
                }
            }
            return nil
        }

        /// Whether the path onto `diagonal` at `step` comes from the diagonal above (an insertion) rather than below.
        static func goesDown(_ diagonal: Int, _ step: Int, _ frontier: [Int], _ offset: Int) -> Bool {
            diagonal == -step || (diagonal != step && frontier[offset + diagonal - 1] < frontier[offset + diagonal + 1])
        }

        /// Walks the trace back from the end, noting each diagonal run as matched lines; only for a search that kept it.
        func matches() -> [Int: Int] {
            var pairs: [Int: Int] = [:]
            var oldIndex = old.count
            var newIndex = new.count
            for step in stride(from: trace.count - 1, through: 0, by: -1) {
                let previous = trace[step]
                let diagonal = oldIndex - newIndex
                var startOld = 0
                var previousOld = 0
                var previousNew = 0
                if step > 0 {
                    let previousDiagonal = Self.goesDown(diagonal, step, previous, offset) ? diagonal + 1 : diagonal - 1
                    previousOld = previous[offset + previousDiagonal]
                    previousNew = previousOld - previousDiagonal
                    startOld = previousDiagonal == diagonal + 1 ? previousOld : previousOld + 1
                }
                while oldIndex > startOld {
                    oldIndex -= 1
                    newIndex -= 1
                    pairs[oldIndex] = newIndex
                }
                oldIndex = previousOld
                newIndex = previousNew
            }
            return pairs
        }
    }
}
