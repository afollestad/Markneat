import Foundation

/// Replacing text around parts that must stay as they are: what Writing Tools does to a context holding code, a table,
/// or an inline image or footnote marker, which it was told to leave alone (`NSWritingToolsCoordinator.Context`'s
/// excluded text).
extension MarkdownDocument {
    /// Replaces `range` of the document's text (`DocumentText`'s offsets) with `string`, leaving each of `kept` (runs of
    /// that text: a leaf without inline text and the breaks around it, or an image or footnote marker inside a
    /// paragraph) as it is.
    ///
    /// Each kept run inside `range` must appear in `string`, in order; the text between two of them replaces the text
    /// between them, each piece as `replaceText(from:to:with:)` puts it in, so the text comes out exactly as `string`
    /// lays it out. A piece within one block's line goes in word by word (`WordDiff`), so what comes back as it was keeps
    /// its styles. Returns whether it went in; where it can't (a kept run missing from `string` or cut by `range`'s
    /// edge, or a change reaching into a leaf without inline text), the document is left as it was.
    public mutating func replaceText(in range: Range<Int>, with string: String, keeping kept: [Range<Int>]) -> Bool {
        let text = DocumentText(self)
        guard range.lowerBound >= 0, range.upperBound <= text.length else {
            return false
        }
        let original = Array(text.string(in: range).utf16)
        let replacement = Array(string.utf16)
        // Each piece between kept runs, as a range of the original and what replaces it.
        var pieces: [(original: Range<Int>, replacement: ArraySlice<UInt16>)] = []
        var matches: [(kept: ArraySlice<UInt16>, found: Range<Int>)] = []
        var cursor = 0
        var searchFrom = 0
        // An insertion inside a kept run would change it as surely as a replacement across its edge.
        guard !kept.contains(where: { $0.lowerBound < range.lowerBound && range.lowerBound < $0.upperBound }) else {
            return false
        }
        for run in kept.sorted(by: { $0.lowerBound < $1.lowerBound }) where run.overlaps(range) {
            guard range.lowerBound <= run.lowerBound, run.upperBound <= range.upperBound else {
                return false
            }
            let local = (run.lowerBound - range.lowerBound)..<(run.upperBound - range.lowerBound)
            guard let found = Self.firstRange(of: original[local], in: replacement, from: searchFrom) else {
                return false
            }
            pieces.append((cursor..<local.lowerBound, replacement[searchFrom..<found.lowerBound]))
            matches.append((original[local], found))
            cursor = local.upperBound
            searchFrom = found.upperBound
        }
        pieces.append((cursor..<original.count, replacement[searchFrom...]))
        // A paragraph added or taken out: the kept breaks, each matched where it first appears, can pair a block's text
        // with another's, whose words a diff would take for its own. Whole pieces then, as typed over. Likewise kept text
        // a rewrite could hold as plain text (a code span's), found again before the next is: which it is isn't known,
        // and set against the wrong one, a diff would spread a style around it over other words.
        let sameLines = original.count(where: { $0 == 0x0A }) == replacement.count(where: { $0 == 0x0A })
        let hunks = changes(
            of: pieces, in: range, text: text, units: (original, replacement), diffing: sameLines && !Self.ambiguous(matches, in: replacement)
        )
        var edited = self
        // The definitions read once, past every piece.
        let replaced = edited.readingDefinitionsOnce { edited in
            // From the last, so each piece's offsets are still the original's.
            for hunk in hunks.reversed() {
                guard let start = text.position(at: range.lowerBound + hunk.old.lowerBound),
                      let end = text.position(at: range.lowerBound + hunk.old.upperBound),
                      edited.replaceText(from: start, to: end, with: String(decoding: replacement[hunk.new], as: UTF16.self)) != nil else {
                    return false
                }
            }
            return true
        }
        guard replaced else {
            return false
        }
        self = edited
        return true
    }

    /// The changes `pieces` make, in order, as `replaceText(in:with:keeping:)` puts them in: word by word where
    /// `diffing` (`hunks(of:in:diffing:whole:)`), marks replaced by words cut at a style's edge (`splittingMarks`), and
    /// fitted to the styles (`fittingStyles`). Struck text a change reaches: its piece goes in whole, struck text in it
    /// dropped, as one replacement of it would; rewritten words a strike went over would show struck, saying the sentence
    /// otherwise. A word Proofread fixes (a piece of its own) keeps the strike over it.
    private func changes(
        of pieces: [(original: Range<Int>, replacement: ArraySlice<UInt16>)], in range: Range<Int>, text: DocumentText,
        units: (original: [UInt16], replacement: [UInt16]), diffing: Bool
    ) -> [WordDiff.Hunk] {
        let (original, replacement) = units
        var diffed = Self.hunks(of: pieces, in: original, diffing: diffing)
        var styles = styles(changedBy: diffed, in: range, text: text)
        let struck = Self.pieces(pieces.map(\.original), whereChanges: diffed, reach: styles.struck)
        if !struck.isEmpty {
            diffed = Self.hunks(of: pieces, in: original, diffing: diffing, whole: struck)
            styles = self.styles(changedBy: diffed, in: range, text: text)
        }
        let split = Self.splittingMarks(diffed, at: styles.all, original: original, replacement: replacement)
        return Self.fittingStyles(split, pieces: pieces.map(\.original), styles: styles.all)
    }

    /// Each piece's changes, as ranges of `original` and of the replacement the pieces' come from, word by word
    /// (`WordDiff`) where `diffing`: what comes back as it was keeps its styles, and a typo fixed inside a bare link is
    /// an edit of the link alone, which it follows. A piece holding a line feed (one Writing Tools adds: it keeps the
    /// breaks between blocks) is one change, its lines going in as `replaceText(from:to:with:)` lays them out, each block
    /// a line replaces kept: a diff could pair a break with other text, moving it into another block. So is a piece
    /// one of whose changes replaces words with words and moves one (puts in one another change takes out, anywhere, or
    /// takes out one another puts in: `[Safari](u) or Chrome` for `Chrome or Safari`): its words don't stand for the
    /// ones they replace, and a style over one would go to another. Words only put in (one moved there among them) are
    /// new words where they land, taking a style they land within, as typed there.
    private static func hunks(
        of pieces: [(original: Range<Int>, replacement: ArraySlice<UInt16>)], in original: [UInt16], diffing: Bool, whole: Set<Int> = []
    ) -> [WordDiff.Hunk] {
        let diffs = pieces.enumerated().map { index, piece in
            let (old, new) = (Array(original[piece.original]), Array(piece.replacement))
            let diffs = diffing && !whole.contains(index) && !old.contains(0x0A) && !new.contains(0x0A)
            return (old: old, new: new, hunks: diffs ? WordDiff.hunks(from: old, to: new) : nil)
        }
        // Each hunk's words (case folded) it takes out and puts in, less those it holds on both sides (one the comparison
        // didn't pair, or one only recased, isn't moved); and how many times the change takes out, and puts in, each.
        // A piece going in whole counts as one change of all its text: a word moved into or out of it is still a move.
        let net = diffs.map { diff in
            diff.hunks.map { $0.map { netWords(diff.old[$0.old], diff.new[$0.new]) } } ?? [netWords(diff.old[...], diff.new[...])]
        }
        var (removed, added) = ([[UInt16]: Int](), [[UInt16]: Int]())
        for hunk in net.joined() {
            removed.merge(hunk.out, uniquingKeysWith: +)
            added.merge(hunk.in, uniquingKeysWith: +)
        }
        var hunks: [WordDiff.Hunk] = []
        for ((piece, diff), words) in zip(zip(pieces, diffs), net) {
            // A hunk replacing words, one of which another puts in, or putting in one another takes out.
            let moves = diff.hunks == nil || words.contains { hunk in
                !hunk.out.isEmpty && !hunk.in.isEmpty
                    && (hunk.out.keys.contains { added[$0, default: 0] > 0 } || hunk.in.keys.contains { removed[$0, default: 0] > 0 })
            }
            let whole = diff.old == diff.new ? [] : [WordDiff.Hunk(old: 0..<diff.old.count, new: 0..<diff.new.count)]
            for hunk in moves ? whole : diff.hunks ?? [] {
                let (oldBase, newBase) = (piece.original.lowerBound, piece.replacement.startIndex)
                hunks.append(WordDiff.Hunk(
                    old: (oldBase + hunk.old.lowerBound)..<(oldBase + hunk.old.upperBound),
                    new: (newBase + hunk.new.lowerBound)..<(newBase + hunk.new.upperBound)
                ))
            }
        }
        return hunks
    }

    /// The words (case folded, counted) `old` holds that `new` doesn't, and the other way.
    private static func netWords(_ old: ArraySlice<UInt16>, _ new: ArraySlice<UInt16>) -> (out: [[UInt16]: Int], in: [[UInt16]: Int]) {
        func counts(_ units: ArraySlice<UInt16>) -> [[UInt16]: Int] {
            WordDiff.words(in: units).reduce(into: [:]) { $0[WordDiff.folded($1[...]), default: 0] += 1 }
        }
        var (out, put) = (counts(old), counts(new))
        for (word, count) in out {
            let both = min(count, put[word, default: 0])
            out[word] = count - both == 0 ? nil : count - both
            put[word] = put[word, default: 0] - both == 0 ? nil : put[word, default: 0] - both
        }
        return (out, put)
    }

    /// `hunks` (of the range's text, in order, each in one of `pieces`) widened and joined so that a style (`styles`) over text
    /// they change covers each whole or holds none of it, within its piece. A style covering a hunk goes over its
    /// replacement, one inside a hunk goes with it (`InlineContent.replacing`); one a hunk cuts across would keep only its
    /// part outside (a link left over `the `), so the hunk takes it in whole, as one replacement of all the text would.
    /// Only as far as the piece's edge: past it is text kept as it is (a code span or image in the link), or outside the
    /// range, as one replacement of the piece leaves it.
    private static func fittingStyles(_ hunks: [WordDiff.Hunk], pieces: [Range<Int>], styles: [Range<Int>]) -> [WordDiff.Hunk] {
        guard !hunks.isEmpty else {
            return hunks
        }
        let (held, clamped) = distributed(hunks, styles, over: pieces)
        var spans: [Range<Int>] = []
        for index in pieces.indices where !held[index].isEmpty {
            spans += fitted(held[index], to: clamped[index])
        }
        // Each span's replacement: its text, changed by the hunks it holds, where the hunks before it moved it.
        var result: [WordDiff.Hunk] = []
        var (next, shift) = (0, 0)
        for span in spans {
            while next < hunks.count, hunks[next].old.upperBound <= span.lowerBound, !holds(span, hunks[next].old) {
                shift += hunks[next].new.count - hunks[next].old.count
                next += 1
            }
            var (growth, held) = (0, 0)
            while next < hunks.count, holds(span, hunks[next].old) {
                growth += hunks[next].new.count - hunks[next].old.count
                (next, held) = (next + 1, held + 1)
            }
            guard held > 0 else {
                continue
            }
            let lower = span.lowerBound + shift
            result.append(WordDiff.Hunk(old: span, new: lower..<(lower + span.count + growth)))
            shift += growth
        }
        return result
    }

    /// `hunks` with each that puts words in place of only marks or blanks at a style's edge (`**Note:**` for `Note that
    /// you should`) cut in two there: the marks taken out, and the words put in at the edge, outside the style, as typed
    /// there. Taken whole, the style would cover the hunk and go over all the words, none of which stands for a word it
    /// held; a style holding the marks within goes over the words put in among its own.
    private static func splittingMarks(
        _ hunks: [WordDiff.Hunk], at styles: [Range<Int>], original: [UInt16], replacement: [UInt16]
    ) -> [WordDiff.Hunk] {
        hunks.flatMap { hunk -> [WordDiff.Hunk] in
            let (old, new) = (hunk.old, hunk.new)
            guard !old.isEmpty, WordDiff.words(in: original[old]).isEmpty, !WordDiff.words(in: replacement[new]).isEmpty else {
                return [hunk]
            }
            if styles.contains(where: { $0.upperBound == old.upperBound && $0.lowerBound <= old.lowerBound }) {
                return [WordDiff.Hunk(old: old, new: new.lowerBound..<new.lowerBound), WordDiff.Hunk(old: old.upperBound..<old.upperBound, new: new)]
            }
            if styles.contains(where: { $0.lowerBound == old.lowerBound && $0.upperBound > old.upperBound }) {
                return [WordDiff.Hunk(old: old.lowerBound..<old.lowerBound, new: new), WordDiff.Hunk(old: old, new: new.upperBound..<new.upperBound)]
            }
            return [hunk]
        }
    }

    /// The indices of `pieces` (in order, apart) holding a change that reaches into any of `struck` (overlapping it, or
    /// put in strictly inside it): a search of each, the struck text joined where it overlaps.
    private static func pieces(_ pieces: [Range<Int>], whereChanges hunks: [WordDiff.Hunk], reach struck: [Range<Int>]) -> Set<Int> {
        guard !struck.isEmpty else {
            return []
        }
        var runs: [Range<Int>] = []
        for range in struck.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = runs.last, last.upperBound > range.lowerBound {
                runs[runs.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                runs.append(range)
            }
        }
        var found = Set<Int>()
        for hunk in hunks {
            let old = hunk.old
            // The first struck run ending past the change's start, which alone can reach it from before or within.
            let run = firstIndex(in: runs) { $0.upperBound > old.lowerBound }
            let reaches = run < runs.count
                && (old.isEmpty ? runs[run].lowerBound < old.lowerBound : runs[run].lowerBound < old.upperBound)
            let piece = firstIndex(in: pieces) { $0.upperBound >= old.upperBound }
            if reaches, piece < pieces.count, pieces[piece].lowerBound <= old.lowerBound {
                found.insert(piece)
            }
        }
        return found
    }

    /// The first index of `ranges` whose range `isPast` holds for, `isPast` being false before it and true from it on.
    private static func firstIndex(in ranges: [Range<Int>], where isPast: (Range<Int>) -> Bool) -> Int {
        var (lower, upper) = (0, ranges.count)
        while lower < upper {
            let middle = (lower + upper) / 2
            (lower, upper) = isPast(ranges[middle]) ? (lower, middle) : (middle + 1, upper)
        }
        return lower
    }

    /// The styles over the text of the leaves `hunks` change (those that stretch over a replacement, `InlineStyle`), as
    /// ranges of `range`'s text; and of them, the struck text.
    private func styles(changedBy hunks: [WordDiff.Hunk], in range: Range<Int>, text: DocumentText) -> (all: [Range<Int>], struck: [Range<Int>]) {
        var styles: [Range<Int>] = []
        var struck: [Range<Int>] = []
        var leaves = Set<Int>()
        for hunk in hunks {
            guard let (leaf, start) = text.leaf(containing: range.lowerBound + hunk.old.lowerBound), leaves.insert(leaf).inserted,
                  case .inline(let inline) = content(at: leaf) else {
                continue
            }
            let shift = start - range.lowerBound
            for span in inline.spans where span.style.stretches {
                styles.append((span.range.lowerBound + shift)..<(span.range.upperBound + shift))
                if case .strikethrough = span.style {
                    struck.append(styles[styles.count - 1])
                }
            }
        }
        return (styles, struck)
    }

    /// Each piece's hunks' text (`hunks` in order, each in one piece), and the styles reaching into a piece holding any,
    /// clamped to it: one pass over the pieces in order, and a search for each style's first.
    private static func distributed(
        _ hunks: [WordDiff.Hunk], _ styles: [Range<Int>], over pieces: [Range<Int>]
    ) -> (held: [[Range<Int>]], clamped: [[Range<Int>]]) {
        var held = [[Range<Int>]](repeating: [], count: pieces.count)
        var piece = 0
        for hunk in hunks {
            while piece < pieces.count, !(pieces[piece].lowerBound <= hunk.old.lowerBound && hunk.old.upperBound <= pieces[piece].upperBound) {
                piece += 1
            }
            if piece < pieces.count {
                held[piece].append(hunk.old)
            }
        }
        var clamped = [[Range<Int>]](repeating: [], count: pieces.count)
        for style in styles {
            // The first piece ending past the style's start.
            var (index, upper) = (0, pieces.count)
            while index < upper {
                let middle = (index + upper) / 2
                (index, upper) = pieces[middle].upperBound > style.lowerBound ? (index, middle) : (middle + 1, upper)
            }
            while index < pieces.count, pieces[index].lowerBound < style.upperBound {
                if !held[index].isEmpty, case let piece = style.clamped(to: pieces[index]), !piece.isEmpty {
                    clamped[index].append(piece)
                }
                index += 1
            }
        }
        return (held, clamped)
    }

    /// `spans` (hunks' text, in order) widened over each style one cuts across, and joined where they then overlap, until
    /// none does.
    private static func fitted(_ spans: [Range<Int>], to styles: [Range<Int>]) -> [Range<Int>] {
        func reaches(_ style: Range<Int>, _ span: Range<Int>) -> Bool {
            span.isEmpty ? style.lowerBound < span.lowerBound && span.lowerBound < style.upperBound : span.overlaps(style)
        }
        var spans = spans
        var changed = true
        while changed {
            changed = false
            for style in styles {
                let reaching = spans.indices.filter { reaches(style, spans[$0]) }
                guard reaching.contains(where: { !holds(style, spans[$0]) && !holds(spans[$0], style) }),
                      let first = reaching.first, let last = reaching.last else {
                    continue
                }
                let lower = min(spans[first].lowerBound, style.lowerBound)
                spans.replaceSubrange(first...last, with: [lower..<max(spans[last].upperBound, style.upperBound)])
                changed = true
            }
            var joined: [Range<Int>] = []
            for span in spans {
                if let previous = joined.last, previous.upperBound > span.lowerBound || holds(previous, span) {
                    joined[joined.count - 1] = previous.lowerBound..<max(previous.upperBound, span.upperBound)
                } else {
                    joined.append(span)
                }
            }
            changed = changed || joined.count != spans.count
            spans = joined
        }
        return spans
    }

    /// Whether `inner` is within `outer` (`Range.contains` takes any empty range as within): an insertion only strictly,
    /// at neither end, where it's a change of its own; or as the same span.
    private static func holds(_ outer: Range<Int>, _ inner: Range<Int>) -> Bool {
        guard inner.isEmpty, inner != outer else {
            return outer.lowerBound <= inner.lowerBound && inner.upperBound <= outer.upperBound
        }
        return outer.lowerBound < inner.lowerBound && inner.lowerBound < outer.upperBound
    }

    /// Whether a kept run plain text can hold (any but a break or an image's or footnote marker's character: a code
    /// span's, even of marks, `.` or `--`) is found again in `replacement` past where it's matched, before the next
    /// run's match (past that, it couldn't be the one, the runs going in order).
    private static func ambiguous(_ matches: [(kept: ArraySlice<UInt16>, found: Range<Int>)], in replacement: [UInt16]) -> Bool {
        matches.indices.contains { index in
            let (kept, found) = matches[index]
            let end = index + 1 < matches.count ? matches[index + 1].found.lowerBound : replacement.count
            return kept.contains { $0 != 0x0A && $0 != 0xFFFC }
                && firstRange(of: kept, in: replacement, from: found.lowerBound + 1, before: end) != nil
        }
    }

    private static func firstRange(of needle: ArraySlice<UInt16>, in haystack: [UInt16], from start: Int, before end: Int? = nil) -> Range<Int>? {
        var index = start
        while index + needle.count <= min(end ?? haystack.count, haystack.count) {
            if haystack[index..<(index + needle.count)].elementsEqual(needle) {
                return index..<(index + needle.count)
            }
            index += 1
        }
        return nil
    }
}
