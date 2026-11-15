import Foundation

/// The quote block style: a quote goes on as the innermost container of the blocks it wraps, as the `>` shortcut puts
/// one, and comes off them the same way.
extension MarkdownDocument {
    /// The quote style's fit: a leaf whose innermost container is a quote has it. A table's rows go together and front
    /// matter only opens a document, so neither takes a quote; nor does a raw block, which would read as something else.
    /// A blank line (`writesNothing`) shows no quote of its own either, so it doesn't clear the check mark: it goes in a
    /// quote only between blocks that do (`quote(_:)`).
    func quoteFit(at index: Int) -> StyleFit {
        let leaf = leaves[index]
        switch leaf.kind {
        case .tableRow, .frontMatter, .raw:
            return .ignores
        default:
            if case .quote = leaf.containers.frames.last {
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

    /// Wraps the leaves in `range` without a quote of their own in new quotes, one for each run that shares containers.
    /// A run's leading blank lines stay out, since a quote can't open on one (Markdown reads it as the gap before the
    /// quote); blank lines alone become one empty quote.
    mutating func quote(_ range: Range<Int>) {
        let blanks = Set(range.filter { writesNothing(at: $0) && quoteFit(at: $0) == .ignores })
        for run in runs(in: range, where: { quoteFit(at: $0) == .takes || blanks.contains($0) }) {
            let start = run.first { !blanks.contains($0) }
            wrapInQuote(start.map { $0..<run.upperBound } ?? run.lowerBound..<(run.lowerBound + 1))
        }
    }

    /// Puts the leaves of `run`, which share their containers, in one new quote inside them.
    mutating func wrapInQuote(_ run: Range<Int>) {
        let containers = leaves[run.lowerBound].containers
        let quote = ContainerFrame.quote(id: makeIdentifier())
        rewriteContainers(in: run) { $0 + [quote] }
        settleOpeningParagraph(at: run.lowerBound)
        cutList(runningPast: run, in: containers)
    }

    /// Takes the innermost quote off the leaves in `range` that have one. What's left of a quote after a leaf that left
    /// it is a quote of its own (`separateQuoteRuns`), and a block out of its quote that writes nothing (an emptied
    /// quote) lets the lists on either side meet.
    mutating func unquote(_ range: Range<Int>) {
        let quoted = range.filter { quoteFit(at: $0) == .has }
        var region = range
        var seen: Set<UInt64> = []
        for index in quoted {
            let depth = leaves[index].containers.depth - 1
            if seen.insert(leaves[index].containers.frames[depth].id).inserted {
                let extent = extent(ofFrameAt: depth, around: index)
                region = min(region.lowerBound, extent.lowerBound)..<max(region.upperBound, extent.upperBound)
            }
        }
        for run in runs(in: range, where: { quoteFit(at: $0) == .has }) {
            rewriteContainers(in: run) { Array($0.dropLast()) }
        }
        separateQuoteRuns(in: region)
        for index in quoted {
            settleEmptyLeaf(at: index)
            settleLists(around: index)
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
