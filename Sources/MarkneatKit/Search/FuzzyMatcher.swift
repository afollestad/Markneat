import Foundation

/// How well a query matched a candidate: higher is better, and where each query character landed, as character offsets
/// into the candidate, for highlighting.
public struct FuzzyMatch: Sendable, Equatable {
    public let score: Int
    public let positions: [Int]

    public init(score: Int, positions: [Int]) {
        self.score = score
        self.positions = positions
    }
}

/// Quick Open's matching, in the manner of VS Code's: every character of the query must appear in the candidate in
/// order, case aside, and of all the ways they can line up, the best scoring one counts. Characters score more at the
/// start of a word (after a separator, or a camel-case hump), more again in the file's name than in its folders', and
/// more for following the previous match directly, so `qo` ranks `QuickOpen.md` above `aquarium/photos.md`.
///
/// Spaces in the query are ignored, so `trip japan` finds `Trips/Japan.md`.
public struct FuzzyMatcher: Sendable {
    /// Candidates longer than this aren't scored: lining up a query in one costs its length times the query's.
    static let maxCandidateLength = 1_024

    private let query: [Character]

    public init(query: String) {
        self.query = query.filter { !$0.isWhitespace }.map(Self.folded)
    }

    public var isEmpty: Bool {
        query.isEmpty
    }

    /// The best way `query` lines up in `candidate`, or `nil` when it doesn't.
    public func match(_ candidate: String) -> FuzzyMatch? {
        guard !query.isEmpty else {
            return FuzzyMatch(score: 0, positions: [])
        }
        let original = Array(candidate)
        guard original.count >= query.count, original.count <= Self.maxCandidateLength else {
            return nil
        }
        // Folded whole, once per candidate; only a candidate whose folding changes its length is folded a character at a time.
        var folded = Array(candidate.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
        if folded.count != original.count {
            folded = original.map(Self.folded)
        }
        guard isSubsequence(of: folded) else {
            return nil
        }
        let nameStart = (original.lastIndex(of: "/").map { $0 + 1 }) ?? 0
        let bonuses = original.indices.map { bonus(at: $0, in: original, nameStart: nameStart) }
        return align(folded, bonuses: bonuses)
    }

    /// Scores of a character match by where it falls, before following another match counts.
    private enum Score {
        static let match = 1
        static let wordStart = 8
        static let camelHump = 7
        static let nameStart = 12
        static let inName = 3
        static let consecutive = 6
        /// What any gap between two matches costs, besides a point per character skipped.
        static let gap = 2
    }

    private func isSubsequence(of candidate: [Character]) -> Bool {
        var next = 0
        for character in candidate where next < query.count && character == query[next] {
            next += 1
        }
        return next == query.count
    }

    private func bonus(at index: Int, in candidate: [Character], nameStart: Int) -> Int {
        var bonus = Score.match
        if index >= nameStart {
            bonus += Score.inName
        }
        if index == nameStart {
            bonus += Score.nameStart
        } else if index == 0 || Self.separators.contains(candidate[index - 1]) {
            bonus += Score.wordStart
        } else if candidate[index].isUppercase, candidate[index - 1].isLowercase {
            bonus += Score.camelHump
        }
        return bonus
    }

    private static let separators: Set<Character> = ["/", "\\", "-", "_", ".", " "]

    /// The best alignment, by dynamic programming over (query character, candidate position): each cell holds the best
    /// score of the query so far with its last character at that position. A cell follows either the cell diagonally
    /// above it, earning the consecutive bonus, or the best cell further left in the row above, less a penalty that grows
    /// with the gap between them, so scattered word starts don't outrank a run. The gap penalty is linear, so a running
    /// maximum of each cell's score plus its position finds the best of those in one pass per row.
    private func align(_ candidate: [Character], bonuses: [Int]) -> FuzzyMatch? {
        let width = candidate.count
        let none = Int.min / 4
        var rows: [[Int]] = []
        var from: [[Int]] = []
        rows.reserveCapacity(query.count)
        from.reserveCapacity(query.count)
        for (row, character) in query.enumerated() {
            var scores = [Int](repeating: none, count: width)
            var origins = [Int](repeating: -1, count: width)
            // The best of (score + position) in the row above, strictly before the position before this one.
            var bestBefore = none
            var bestBeforeAt = -1
            for column in 0..<width {
                if row > 0, column >= 2, rows[row - 1][column - 2] > none, rows[row - 1][column - 2] + column - 2 > bestBefore {
                    bestBefore = rows[row - 1][column - 2] + column - 2
                    bestBeforeAt = column - 2
                }
                guard candidate[column] == character else {
                    continue
                }
                if row == 0 {
                    scores[column] = bonuses[column]
                    continue
                }
                let adjacent = column >= 1 && rows[row - 1][column - 1] > none ? rows[row - 1][column - 1] + Score.consecutive : none
                // A gap of `g` characters costs `Score.gap + g`.
                let gapped = bestBefore > none ? bestBefore - column + 1 - Score.gap : none
                if adjacent > none, adjacent >= gapped {
                    scores[column] = adjacent + bonuses[column]
                    origins[column] = column - 1
                } else if gapped > none {
                    scores[column] = gapped + bonuses[column]
                    origins[column] = bestBeforeAt
                }
            }
            rows.append(scores)
            from.append(origins)
        }
        guard let last = rows.last, let end = last.indices.max(by: { last[$0] < last[$1] }), last[end] > none else {
            return nil
        }
        var positions = [end]
        var column = end
        for row in stride(from: query.count - 1, to: 0, by: -1) {
            column = from[row][column]
            positions.append(column)
        }
        return FuzzyMatch(score: last[end], positions: positions.reversed())
    }

    /// A character as matching compares it: lowercased, and with its diacritics folded, so `e` finds `é`.
    private static func folded(_ character: Character) -> Character {
        String(character).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).first ?? character
    }
}
