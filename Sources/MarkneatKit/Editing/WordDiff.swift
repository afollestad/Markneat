import Foundation

/// What a rewrite of plain text changes, word by word: the runs of a replacement that differ from the text it replaces,
/// so text that comes back as it was keeps its styles (`MarkdownDocument.replaceText(in:with:keeping:)`). Writing Tools
/// hands back plain text, and one replacement over a whole paragraph would drop every link and emphasis inside it.
enum WordDiff {
    /// A run of the old text and the run of the new that replaces it, in UTF-16 units.
    struct Hunk: Equatable {
        let old: Range<Int>
        let new: Range<Int>
    }

    /// The most tokens either side compared word by word, past what both share at either end: beyond that, the
    /// comparison's table (one cell per pair) costs more than a rewrite's styles are worth, and the change is one hunk.
    static let tokenLimit = 1_500

    /// The hunks turning `old` into `new`, in order, none overlapping another, between what both share (in a longest run
    /// of tokens in order), as `changes` cuts them: a word that stands for the one it replaces is a hunk of its own, so a
    /// style over the old word goes to the new, as it would typed over it.
    static func hunks(from old: [UInt16], to new: [UInt16]) -> [Hunk] {
        let oldTokens = tokens(of: old)
        let newTokens = tokens(of: new)
        // What both share at either end, in whole tokens.
        var prefix = 0
        while prefix < oldTokens.count, prefix < newTokens.count, same(oldTokens[prefix], in: old, newTokens[prefix], in: new) {
            prefix += 1
        }
        var suffix = 0
        while suffix < oldTokens.count - prefix, suffix < newTokens.count - prefix,
              same(oldTokens[oldTokens.count - 1 - suffix], in: old, newTokens[newTokens.count - 1 - suffix], in: new) {
            suffix += 1
        }
        let oldMiddle = Array(oldTokens[prefix..<(oldTokens.count - suffix)])
        let newMiddle = Array(newTokens[prefix..<(newTokens.count - suffix)])
        if oldMiddle.isEmpty, newMiddle.isEmpty {
            return []
        }
        guard !oldMiddle.isEmpty, !newMiddle.isEmpty, oldMiddle.count <= tokenLimit, newMiddle.count <= tokenLimit else {
            // The whole changed middle as one hunk.
            let oldLower = oldMiddle.first?.lowerBound ?? (prefix > 0 ? oldTokens[prefix - 1].upperBound : 0)
            let newLower = newMiddle.first?.lowerBound ?? (prefix > 0 ? newTokens[prefix - 1].upperBound : 0)
            return [Hunk(old: oldLower..<(oldMiddle.last?.upperBound ?? oldLower), new: newLower..<(newMiddle.last?.upperBound ?? newLower))]
        }
        return changes(shared(oldMiddle, in: old, newMiddle, in: new), oldMiddle, in: old, newMiddle, in: new)
    }

    /// Runs of word characters (letters, marks, digits, and every character outside the Basic Multilingual Plane), with
    /// an apostrophe, hyphen, period, or underscore between two (`don't`, `e-mail`, `U.S`), and each other unit alone:
    /// a blank, a mark of punctuation, a break, an image's or footnote marker's character. A word a fix puts an
    /// apostrophe in (`dont` for `don't`) stays one token, its replacement one change, which a style over the word
    /// covers.
    static func tokens(of units: [UInt16]) -> [Range<Int>] {
        var tokens: [Range<Int>] = []
        var index = 0
        while index < units.count {
            var end = index + 1
            if isWord(units[index]) {
                while end < units.count,
                      isWord(units[end]) || joinsWords(units[end]) && end + 1 < units.count && isWord(units[end + 1]) {
                    end += 1
                }
            }
            tokens.append(index..<end)
            index = end
        }
        return tokens
    }

    /// The words (`tokens(of:)` of word characters) in `units`.
    static func words(in units: ArraySlice<UInt16>) -> [[UInt16]] {
        let units = Array(units)
        return tokens(of: units).filter { isWord(units[$0.lowerBound]) }.map { Array(units[$0]) }
    }

    private static func isWord(_ unit: UInt16) -> Bool {
        if unit < 0x80 {
            // ASCII without a set lookup: a rewrite's text is mostly ASCII.
            return (0x30...0x39).contains(unit) || (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
        }
        if UTF16.isLeadSurrogate(unit) || UTF16.isTrailSurrogate(unit) {
            return true
        }
        return Unicode.Scalar(unit).map(CharacterSet.alphanumerics.contains) ?? false
    }

    /// Apostrophes (U+0027, U+2019), hyphens (U+002D, U+2010, U+2011), a period, and an underscore.
    private static func joinsWords(_ unit: UInt16) -> Bool {
        unit == 0x27 || unit == 0x2019 || unit == 0x2D || unit == 0x2010 || unit == 0x2011 || unit == 0x2E || unit == 0x5F
    }

    /// A token's text as words are compared: case folded, so a word a rewrite starts or stops a sentence with
    /// (`Docs` for `docs`) is still the word it was.
    static func folded(_ units: ArraySlice<UInt16>) -> [UInt16] {
        Array(String(decoding: units, as: UTF16.self).lowercased().utf16)
    }

    private static func same(_ first: Range<Int>, in old: [UInt16], _ second: Range<Int>, in new: [UInt16]) -> Bool {
        first.count == second.count && old[first].elementsEqual(new[second])
    }

    /// Which of `oldTokens` and of `newTokens` are in a longest run of tokens both share in order.
    private static func shared(
        _ oldTokens: [Range<Int>], in old: [UInt16], _ newTokens: [Range<Int>], in new: [UInt16]
    ) -> (old: [Bool], new: [Bool]) {
        // Tokens as numbers, words case folded, so the table compares integers; one only the new text has is -1. Only
        // words: a recased one ends its stretch (`stretches`), where its hunk goes.
        func key(_ units: ArraySlice<UInt16>) -> [UInt16] {
            units.first.map(isWord) == true ? folded(units) : Array(units)
        }
        var numbers: [[UInt16]: Int] = [:]
        var oldCodes: [Int] = []
        oldCodes.reserveCapacity(oldTokens.count)
        for token in oldTokens {
            let key = key(old[token])
            let code = numbers[key] ?? numbers.count
            numbers[key] = code
            oldCodes.append(code)
        }
        let newCodes = newTokens.map { numbers[key(new[$0])] ?? -1 }
        // `lengths[row * width + column]`: the longest run `oldTokens[row...]` and `newTokens[column...]` share. Filled
        // through buffers: up to `tokenLimit` squared cells, checked one by one otherwise.
        let width = newTokens.count + 1
        var lengths = [UInt16](repeating: 0, count: (oldTokens.count + 1) * width)
        lengths.withUnsafeMutableBufferPointer { lengths in
            oldCodes.withUnsafeBufferPointer { oldCodes in
                newCodes.withUnsafeBufferPointer { newCodes in
                    for row in stride(from: oldCodes.count - 1, through: 0, by: -1) {
                        let here = row * width
                        let below = here + width
                        for column in stride(from: newCodes.count - 1, through: 0, by: -1) {
                            lengths[here + column] = oldCodes[row] == newCodes[column]
                                ? lengths[below + column + 1] + 1
                                : max(lengths[below + column], lengths[here + column + 1])
                        }
                    }
                }
            }
        }
        var oldKept = [Bool](repeating: false, count: oldTokens.count)
        var newKept = [Bool](repeating: false, count: newTokens.count)
        var (row, column) = (0, 0)
        while row < oldTokens.count, column < newTokens.count {
            if oldCodes[row] == newCodes[column] {
                (oldKept[row], newKept[column]) = (true, true)
                (row, column) = (row + 1, column + 1)
            } else if lengths[(row + 1) * width + column] >= lengths[row * width + column + 1] {
                row += 1
            } else {
                column += 1
            }
        }
        return (oldKept, newKept)
    }

    /// The changed stretches as hunks. Between two shared words (or a shared word and an end), where one word at most was
    /// on either side, the changed runs go in apart, tokens paired off one for one from either end while both sides' are
    /// words, or both marks (`nice,` for `welcome;`, `docs,` for `documentation`), what's left between one hunk: there,
    /// a word stands for the one it replaces, and takes its style. Where more words changed, the blanks the comparison
    /// shares between them pin no word to another (`is really important` for `matters a lot` would set `a` for
    /// `really`): all of it is one hunk. Where a side has no token, a hunk is the place between its neighbors.
    private static func changes(
        _ kept: (old: [Bool], new: [Bool]), _ oldTokens: [Range<Int>], in old: [UInt16], _ newTokens: [Range<Int>], in new: [UInt16]
    ) -> [Hunk] {
        let (stretches, recased) = stretches(kept, oldTokens, in: old, newTokens, in: new)
        var hunks: [Hunk] = []
        for (number, runs) in stretches.enumerated() {
            defer {
                if let hunk = recased[number] {
                    hunks.append(hunk)
                }
            }
            guard let first = runs.first, let last = runs.last else {
                continue
            }
            let oldWords = runs.reduce(0) { count, run in count + run.old.count { isWord(old[oldTokens[$0].lowerBound]) } }
            let newWords = runs.reduce(0) { count, run in count + run.new.count { isWord(new[newTokens[$0].lowerBound]) } }
            guard oldWords <= 1, newWords <= 1 else {
                let olds = first.old.lowerBound..<last.old.upperBound
                hunks.append(Hunk(old: units(of: olds, in: oldTokens), new: units(of: first.new.lowerBound..<last.new.upperBound, in: newTokens)))
                continue
            }
            for run in runs {
                hunks += paired(run, oldTokens, in: old, newTokens, in: new)
            }
        }
        return hunks
    }

    /// The changed runs, by token, gathered by the stretch between shared words they lie in; and, by stretch, the
    /// shared word ending it where its case changed, a hunk of its own after the stretch's (a style over it goes over
    /// it recased).
    private static func stretches(
        _ kept: (old: [Bool], new: [Bool]), _ oldTokens: [Range<Int>], in old: [UInt16], _ newTokens: [Range<Int>], in new: [UInt16]
    ) -> (stretches: [[(old: Range<Int>, new: Range<Int>)]], recased: [Int: Hunk]) {
        var stretches: [[(old: Range<Int>, new: Range<Int>)]] = [[]]
        var recased: [Int: Hunk] = [:]
        var (oldStart, newStart) = (0, 0)
        while oldStart < oldTokens.count || newStart < newTokens.count {
            var (oldEnd, newEnd) = (oldStart, newStart)
            while oldEnd < oldTokens.count, !kept.old[oldEnd] {
                oldEnd += 1
            }
            while newEnd < newTokens.count, !kept.new[newEnd] {
                newEnd += 1
            }
            if oldEnd > oldStart || newEnd > newStart {
                stretches[stretches.count - 1].append((oldStart..<oldEnd, newStart..<newEnd))
            }
            // Past the shared token both stopped at (kept tokens pair up in order); a word ends the stretch.
            if oldEnd < oldTokens.count, newEnd < newTokens.count, !same(oldTokens[oldEnd], in: old, newTokens[newEnd], in: new) {
                recased[stretches.count - 1] = Hunk(old: oldTokens[oldEnd], new: newTokens[newEnd])
            }
            if oldEnd < oldTokens.count, isWord(old[oldTokens[oldEnd].lowerBound]) {
                stretches.append([])
            }
            (oldStart, newStart) = (oldEnd + 1, newEnd + 1)
        }
        return (stretches, recased)
    }

    /// The units `tokens` (indices into `side`) cover; for none, the place between their neighbors.
    private static func units(of tokens: Range<Int>, in side: [Range<Int>]) -> Range<Int> {
        guard let first = tokens.first, let last = tokens.last else {
            let place = tokens.lowerBound < side.count ? side[tokens.lowerBound].lowerBound : (side.last?.upperBound ?? 0)
            return place..<place
        }
        return side[first].lowerBound..<side[last].upperBound
    }

    /// One changed run's hunks: tokens paired off one for one from either end while both sides' are words or both
    /// marks, what's left between one hunk.
    private static func paired(
        _ run: (old: Range<Int>, new: Range<Int>), _ oldTokens: [Range<Int>], in old: [UInt16], _ newTokens: [Range<Int>], in new: [UInt16]
    ) -> [Hunk] {
        func alike(_ oldToken: Int, _ newToken: Int) -> Bool {
            isWord(old[oldTokens[oldToken].lowerBound]) == isWord(new[newTokens[newToken].lowerBound])
        }
        var (oldLower, newLower, oldUpper, newUpper) = (run.old.lowerBound, run.new.lowerBound, run.old.upperBound, run.new.upperBound)
        while oldLower < oldUpper, newLower < newUpper, alike(oldLower, newLower) {
            (oldLower, newLower) = (oldLower + 1, newLower + 1)
        }
        while oldLower < oldUpper, newLower < newUpper, alike(oldUpper - 1, newUpper - 1) {
            (oldUpper, newUpper) = (oldUpper - 1, newUpper - 1)
        }
        let pairs = { (olds: Range<Int>, news: Range<Int>) in
            zip(olds, news).filter { !same(oldTokens[$0], in: old, newTokens[$1], in: new) }
                .map { Hunk(old: oldTokens[$0], new: newTokens[$1]) }
        }
        var hunks = pairs(run.old.lowerBound..<oldLower, run.new.lowerBound..<newLower)
        if oldUpper > oldLower || newUpper > newLower {
            hunks.append(Hunk(old: units(of: oldLower..<oldUpper, in: oldTokens), new: units(of: newLower..<newUpper, in: newTokens)))
        }
        return hunks + pairs(oldUpper..<run.old.upperBound, newUpper..<run.new.upperBound)
    }
}
