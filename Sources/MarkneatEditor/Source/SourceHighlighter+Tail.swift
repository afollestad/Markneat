import MarkneatKit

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
