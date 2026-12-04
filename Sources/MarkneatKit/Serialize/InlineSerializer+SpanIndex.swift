extension InlineSerializer {
    /// `content`'s spans, indexed (`SpanIndex`).
    var spans: SpanIndex {
        lazySpans.index
    }

    /// Answers whether an origin holds a range whole, by binary search where the origins lie apart, as they do from a
    /// parse or an edit: a span at a time over every origin, a paragraph of thousands of both took milliseconds to save.
    struct OriginHolder {
        let origins: [InlineOrigin]
        let apart: Bool

        init(_ origins: [InlineOrigin]) {
            self.origins = origins.sorted { $0.displayRange.lowerBound < $1.displayRange.lowerBound }
            apart = zip(self.origins, self.origins.dropFirst()).allSatisfy { $0.displayRange.upperBound <= $1.displayRange.lowerBound }
        }

        func holds(_ range: Range<Int>) -> Bool {
            guard apart, !range.isEmpty else {
                return origins.contains { $0.displayRange.contains(range) }
            }
            // The last origin starting at or before the range; no other can hold it.
            var low = 0
            var high = origins.count
            while low < high {
                let middle = (low + high) / 2
                if origins[middle].displayRange.lowerBound <= range.lowerBound {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low > 0 && origins[low - 1].displayRange.contains(range)
        }
    }

    /// `content`'s spans indexed for the questions writing asks of each origin and offset: which spans start or end
    /// there, which lie across it, which breaks fall in a range. Asked span by span, a paragraph of thousands of spans
    /// and origins took tens of milliseconds to save.
    struct SpanIndex {
        private let starting: [Int: [InlineSpan]]
        private let ending: [Int: [InlineSpan]]
        /// Non-empty spans' starts in order, and the furthest end among the spans up to each.
        private let starts: [Int]
        private let reach: [Int]
        /// Non-empty spans in order of their starts, and their ends in order.
        private let nonEmpty: [InlineSpan]
        private let ends: [Int]
        /// The same of the non-empty links alone.
        private let linkStarts: [Int]
        private let linkReach: [Int]
        /// Line breaks and soft breaks, in order of their starts.
        private let breaks: [InlineSpan]
        /// The stretches code, images, footnote markers, raw source, and links cover (`standsForItself`), joined and in
        /// order, and the furthest any of them ends.
        private let standing: [Range<Int>]
        let standingEnd: Int?
        /// The offsets line endings (soft breaks, backslash and spaces breaks) cover, and where they end.
        let lineEndingCovers: Set<Int>
        let lineEndingEnds: Set<Int>

        init(_ spans: [InlineSpan]) {
            var starting: [Int: [InlineSpan]] = [:]
            var ending: [Int: [InlineSpan]] = [:]
            for span in spans {
                starting[span.range.lowerBound, default: []].append(span)
                ending[span.range.upperBound, default: []].append(span)
            }
            self.starting = starting
            self.ending = ending
            let nonEmpty = spans.filter { !$0.range.isEmpty }.sorted { $0.range.lowerBound < $1.range.lowerBound }
            self.nonEmpty = nonEmpty
            ends = nonEmpty.map(\.range.upperBound).sorted()
            (starts, reach) = Self.reaches(of: nonEmpty)
            (linkStarts, linkReach) = Self.reaches(of: nonEmpty.filter(\.style.isLink))
            breaks = spans.filter(\.style.isBreak).sorted { $0.range.lowerBound < $1.range.lowerBound }
            var standing: [Range<Int>] = []
            for span in nonEmpty where InlineSerializer.standsForItself(span.style) {
                if let last = standing.last, span.range.lowerBound <= last.upperBound {
                    standing[standing.count - 1] = last.lowerBound..<max(last.upperBound, span.range.upperBound)
                } else {
                    standing.append(span.range)
                }
            }
            self.standing = standing
            standingEnd = spans.filter { InlineSerializer.standsForItself($0.style) }.map(\.range.upperBound).max()
            let lineEndings = spans.filter { span in
                switch span.style {
                case .softBreak, .hardBreak(.backslash), .hardBreak(.spaces):
                    true
                default:
                    false
                }
            }
            lineEndingCovers = Set(lineEndings.flatMap { Array($0.range) })
            lineEndingEnds = Set(lineEndings.map(\.range.upperBound))
        }

        func starting(at offset: Int) -> [InlineSpan] {
            starting[offset] ?? []
        }

        func ending(at offset: Int) -> [InlineSpan] {
            ending[offset] ?? []
        }

        /// Whether a span starts before `offset` and ends after it.
        func crosses(_ offset: Int) -> Bool {
            let before = Self.count(of: starts) { $0 < offset }
            return before > 0 && reach[before - 1] > offset
        }

        /// Whether a span shares an offset with `range`, as `Range.overlaps` has it.
        func overlaps(_ range: Range<Int>) -> Bool {
            Self.overlaps(range, starts: starts, reach: reach)
        }

        /// The non-empty spans starting in `range`, in order of their starts.
        func nonEmpty(startingIn range: Range<Int>) -> ArraySlice<InlineSpan> {
            let first = Self.count(of: starts) { $0 < range.lowerBound }
            return nonEmpty[first..<max(first, Self.count(of: starts) { $0 < range.upperBound })]
        }

        /// Whether a non-empty span starts or ends strictly inside `range`: overlaps it without holding it whole.
        func hasEdge(strictlyInside range: Range<Int>) -> Bool {
            let inside = (range.lowerBound + 1)..<max(range.lowerBound + 1, range.upperBound)
            let endsBefore = Self.count(of: ends) { $0 < inside.lowerBound }
            return !nonEmpty(startingIn: inside).isEmpty || endsBefore < Self.count(of: ends) { $0 < inside.upperBound }
        }

        /// Whether a link shares an offset with `range`, as `Range.overlaps` has it.
        func overlapsLink(_ range: Range<Int>) -> Bool {
            Self.overlaps(range, starts: linkStarts, reach: linkReach)
        }

        private static func overlaps(_ range: Range<Int>, starts: [Int], reach: [Int]) -> Bool {
            let before = count(of: starts) { $0 < range.upperBound }
            return !range.isEmpty && before > 0 && reach[before - 1] > range.lowerBound
        }

        /// The starts of `spans`, non-empty and in order of their starts, and the furthest end among them up to each.
        private static func reaches(of spans: [InlineSpan]) -> (starts: [Int], reach: [Int]) {
            var furthest = Int.min
            return (spans.map(\.range.lowerBound), spans.map { span in
                furthest = max(furthest, span.range.upperBound)
                return furthest
            })
        }

        /// The breaks starting in `range`.
        func breaks(startingIn range: Range<Int>) -> ArraySlice<InlineSpan> {
            let first = Self.count(of: breaks) { $0.range.lowerBound < range.lowerBound }
            let end = Self.count(of: breaks) { $0.range.lowerBound < range.upperBound }
            return breaks[first..<max(first, end)]
        }

        /// Whether code, an image, a footnote marker, raw source, or a link covers `offset`.
        func standsForItself(at offset: Int) -> Bool {
            let before = Self.count(of: standing) { $0.lowerBound <= offset }
            return before > 0 && standing[before - 1].contains(offset)
        }

        /// How many of `elements`, from the first, `isBefore` holds for, holding for none after the first it doesn't.
        private static func count<Element>(of elements: [Element], where isBefore: (Element) -> Bool) -> Int {
            var low = 0
            var high = elements.count
            while low < high {
                let middle = (low + high) / 2
                if isBefore(elements[middle]) {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }
    }

    /// `content`'s `SpanIndex`, built the first time writing asks: most leaves written never do.
    final class LazySpanIndex {
        private let spans: [InlineSpan]
        private(set) lazy var index = SpanIndex(spans)

        init(_ spans: [InlineSpan]) {
            self.spans = spans
        }
    }
}
