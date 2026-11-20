import Foundation

/// The quote block style. A quote goes on a list the selection holds whole around it (`> - a`), its items going together
/// as its bullets do, and on any other block as the innermost container, as the `>` shortcut puts one (`- > a`); it
/// comes off a block's innermost quote, and with it the list the quote holds the block in.
extension MarkdownDocument {
    /// The quote style's fit: a leaf in a quote at any depth (`> - a` as well as `- > a`) has it. A table's rows go
    /// together and front matter only opens a document, so neither takes a quote; nor does a raw block, which would
    /// read as something else. A blank line (`writesNothing`) shows no quote of its own either, so it doesn't clear the
    /// check mark: it goes in a quote only between blocks that do (`quote(_:)`).
    func quoteFit(at index: Int) -> StyleFit {
        switch leaves[index].kind {
        case .tableRow, .frontMatter, .raw:
            return .ignores
        default:
            if isQuoted(at: index) {
                return .has
            }
            return writesNothing(at: index) ? .ignores : .takes
        }
    }

    /// Whether the quote style turns the leaves in `range` into an empty quote: they're blank lines alone, as an empty
    /// paragraph the caret sits in is.
    func quotesBlankLines(in range: Range<Int>) -> Bool {
        !range.isEmpty && range.allSatisfy { writesNothing(at: $0) && quoteFit(at: $0) == .ignores }
    }

    /// Wraps the leaves in `range` without a quote in new quotes (`quoteUnit`). Units next to one another at one depth
    /// of the same containers share a quote, with the blank lines between and after them; a quote can't open on a blank
    /// line (Markdown reads it as the gap before the quote), so blank lines alone become one empty quote.
    mutating func quote(_ range: Range<Int>) {
        let blanks = Set(range.filter { writesNothing(at: $0) && quoteFit(at: $0) == .ignores })
        guard range.contains(where: { quoteFit(at: $0) == .takes }) else {
            for run in runs(in: range, where: { blanks.contains($0) }) {
                wrapInQuote(run.lowerBound..<(run.lowerBound + 1))
            }
            return
        }
        var groups: [(leaves: Range<Int>, depth: Int)] = []
        var lists: [UInt64: (leaves: Range<Int>, whole: Bool)] = [:]
        var index = range.lowerBound
        while index < range.upperBound {
            guard quoteFit(at: index) == .takes else {
                index += 1
                continue
            }
            let unit = quoteUnit(of: index, in: range, lists: &lists)
            let first = unit.leaves.lowerBound
            if let last = groups.last, last.depth == unit.depth, shares(unit.depth, of: first, with: last.leaves.lowerBound),
               (last.leaves.upperBound..<first).allSatisfy({ blanks.contains($0) && shares(unit.depth, of: first, with: $0) }) {
                groups[groups.count - 1].leaves = last.leaves.lowerBound..<unit.leaves.upperBound
            } else {
                groups.append(unit)
            }
            index = max(index + 1, unit.leaves.upperBound)
        }
        for (number, group) in groups.enumerated() {
            // With the blank lines after it, short of the next quote.
            var upper = group.leaves.upperBound
            let limit = number + 1 < groups.count ? groups[number + 1].leaves.lowerBound : range.upperBound
            while upper < limit, blanks.contains(upper), shares(group.depth, of: group.leaves.lowerBound, with: upper) {
                upper += 1
            }
            wrapInQuote(group.leaves.lowerBound..<upper, atDepth: group.depth)
        }
    }

    /// The leaves a quote over the leaf at `index` takes, and the depth it goes in at: the outermost list the leaf is in
    /// that `range` holds whole, or else the leaf alone, inside its innermost container. `lists` keeps each list met so
    /// far, by list: its leaves, and whether it goes in whole, which its every leaf shares (they're in the same
    /// containers above it).
    private func quoteUnit(
        of index: Int,
        in range: Range<Int>,
        lists: inout [UInt64: (leaves: Range<Int>, whole: Bool)]
    ) -> (leaves: Range<Int>, depth: Int) {
        let frames = leaves[index].containers.frames
        for (depth, frame) in frames.enumerated() {
            guard let id = frame.listItem?.listID else {
                continue
            }
            let list = lists[id] ?? {
                let span = listSpan(id, atDepth: depth, around: index)
                // Each of its leaves in its containers there (a blank line it runs past may not be); none raw, which a
                // quote would read as something else; and none quoted already, whose quote stays its only one.
                let whole = range.lowerBound <= span.lowerBound && span.upperBound <= range.upperBound
                    && span.allSatisfy { !isRaw($0) && shares(depth, of: index, with: $0) && (writesNothing(at: $0) || !isQuoted(at: $0)) }
                return (span, whole)
            }()
            lists[id] = list
            if list.whole {
                return (list.leaves, depth)
            }
        }
        return (index..<(index + 1), frames.count)
    }

    private func isRaw(_ index: Int) -> Bool {
        if case .raw = leaves[index].kind {
            return true
        }
        return false
    }

    /// Whether the leaf at `other` is in the containers the leaf at `index` has down to `depth`.
    private func shares(_ depth: Int, of index: Int, with other: Int) -> Bool {
        let frames = leaves[other].containers.frames
        return frames.count >= depth && frames.prefix(depth) == leaves[index].containers.frames.prefix(depth)
    }

    /// Puts the leaves of `run`, which share their containers down to `depth` (their own, by default), in one new quote
    /// there.
    mutating func wrapInQuote(_ run: Range<Int>, atDepth depth: Int? = nil) {
        let depth = depth ?? leaves[run.lowerBound].containers.depth
        let containers = ContainerPath(Array(leaves[run.lowerBound].containers.frames.prefix(depth)))
        let quote = ContainerFrame.quote(id: makeIdentifier())
        rewriteContainers(in: run) { frames in
            var frames = frames
            frames.insert(quote, at: depth)
            return frames
        }
        settleOpeningParagraph(at: run.lowerBound)
        cutList(runningPast: run, in: containers)
    }

    /// Takes each leaf in `range` that's in a quote out of its innermost quote, and with it every leaf of the list that
    /// quote holds it in, when there is one (`> - a`: the list's items go together). What's left of a quote after leaves
    /// that left it is a quote of its own (`separateQuoteRuns`); a block out of its quote that writes nothing (an emptied
    /// quote) lets the lists on either side meet, and a list out of its quote joins one beside it that reads as one.
    mutating func unquote(_ range: Range<Int>) {
        var units: [(leaves: Range<Int>, quote: UInt64)] = []
        var lists: Set<UInt64> = []
        var quotes: Set<UInt64> = []
        var region = range
        for index in range where quoteFit(at: index) == .has {
            let frames = leaves[index].containers.frames
            guard let depth = frames.lastIndex(where: { $0.listItem == nil }) else {
                continue
            }
            let quote = frames[depth].id
            let list = depth + 1 < frames.count ? frames[depth + 1].listItem?.listID : nil
            // A leaf of a list already taken out of the quote with it.
            if let list, !lists.insert(list).inserted {
                continue
            }
            if quotes.insert(quote).inserted {
                let extent = extent(ofFrameAt: depth, around: index)
                region = min(region.lowerBound, extent.lowerBound)..<max(region.upperBound, extent.upperBound)
            }
            units.append((list.map { listSpan($0, atDepth: depth + 1, around: index) } ?? index..<(index + 1), quote))
        }
        for unit in units {
            rewriteContainers(in: unit.leaves) { frames in
                frames.filter { $0.listItem != nil || $0.id != unit.quote }
            }
        }
        separateQuoteRuns(in: region)
        for unit in units {
            for index in unit.leaves {
                settleEmptyLeaf(at: index)
                settleLists(around: index)
            }
            joinAdjacentLists(at: unit.leaves.upperBound)
            joinAdjacentLists(at: unit.leaves.lowerBound)
        }
    }

    /// Gives each run of a quote's leaves in `region` after its first a quote of its own: Markdown reads leaves of a
    /// quote that other blocks part as two quotes, and a list in it that ran on past the gap as two lists.
    private mutating func separateQuoteRuns(in region: Range<Int>) {
        var runs: [UInt64: [Range<Int>]] = [:]
        var order: [UInt64] = []
        for index in region {
            for case .quote(let quote) in leaves[index].containers.frames {
                guard var parts = runs[quote] else {
                    runs[quote] = [index..<(index + 1)]
                    order.append(quote)
                    continue
                }
                if let last = parts.last, last.upperBound == index {
                    parts[parts.count - 1] = last.lowerBound..<(index + 1)
                } else {
                    parts.append(index..<(index + 1))
                }
                runs[quote] = parts
            }
        }
        for quote in order {
            for run in runs[quote, default: []].dropFirst() {
                renameQuote(quote, in: run)
            }
        }
    }

    /// Gives the leaves of `run` a new quote in place of `quote`, and cuts each list in it that ran on from before.
    private mutating func renameQuote(_ quote: UInt64, in run: Range<Int>) {
        let renamed = ContainerFrame.quote(id: makeIdentifier())
        rewriteContainers(in: run) { frames in
            frames.map { $0 == .quote(id: quote) ? renamed : $0 }
        }
        let afterIndex = visibleLeaf(from: run.lowerBound, step: 1) ?? run.lowerBound
        let after = leaves[afterIndex].containers.frames
        let before = (run.lowerBound > 0 ? visibleLeaf(from: run.lowerBound - 1, step: -1) : nil).map { leaves[$0].containers.frames } ?? []
        // Only lists inside the quote: the items around it go on through the gap, as the quote's parts are in them.
        let quoteDepth = after.firstIndex(of: renamed) ?? after.count
        for depth in after.indices where depth > quoteDepth && depth < before.count {
            if let list = after[depth].listItem?.listID, before[depth].listItem?.listID == list {
                splitList(list, atDepth: depth, from: afterIndex)
            }
        }
    }
}
