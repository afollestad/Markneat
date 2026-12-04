/// Leaves re-parsed together to check a save (`Writer.verifyRewrittenLeaves`): a top-level window's, or one inside
/// containers, `inside.depth` of them, read from its text without their prefixes.
struct VerificationWindow {
    let leaves: ClosedRange<Int>
    let inside: (depth: Int, text: [UInt8])?
}

/// A run of leaves split into the blocks they make at one container depth (`Writer.group(of:level:)`), with which of
/// those hold only empty paragraphs (blank lines) worked out as windows ask, and kept: windows pass over a stretch of
/// blank ones, and asking group by group for each rewritten leaf took 5,000 empty paragraphs a third of a second to save.
final class WindowGroups {
    let starts: [Int]
    let end: Int
    /// For each group asked about: the nearest at or before it that shows more than blank lines (-1 for none), and at
    /// or after it (`starts.count` for none).
    private var lastShowing: [Int?]
    private var nextShowing: [Int?]

    init(level: Int, run: Range<Int>, in writer: Writer) {
        var starts: [Int] = []
        for index in run where index == run.lowerBound
            || Writer.group(of: writer.leaves[index - 1], level: level) != Writer.group(of: writer.leaves[index], level: level) {
            starts.append(index)
        }
        self.starts = starts
        end = run.upperBound
        lastShowing = Array(repeating: nil, count: starts.count)
        nextShowing = Array(repeating: nil, count: starts.count)
    }

    func range(ofGroup group: Int) -> Range<Int> {
        starts[group]..<(group + 1 < starts.count ? starts[group + 1] : end)
    }

    func lastShowing(atOrBefore group: Int, in writer: Writer) -> Int {
        var current = group
        var found = -1
        while current >= 0 {
            if let known = lastShowing[current] {
                found = known
                break
            }
            if !isBlank(current, in: writer) {
                found = current
                break
            }
            current -= 1
        }
        // Every group passed over finds the same, asked again.
        for passed in max(current, 0)...max(group, 0) where group >= 0 {
            lastShowing[passed] = found
        }
        return found
    }

    func nextShowing(atOrAfter group: Int, in writer: Writer) -> Int {
        var current = group
        var found = starts.count
        while current < starts.count {
            if let known = nextShowing[current] {
                found = known
                break
            }
            if !isBlank(current, in: writer) {
                found = current
                break
            }
            current += 1
        }
        for passed in group..<min(current + 1, starts.count) {
            nextShowing[passed] = found
        }
        return found
    }

    /// Whether group `group` holds only empty paragraphs, written as blank lines.
    private func isBlank(_ group: Int, in writer: Writer) -> Bool {
        range(ofGroup: group).allSatisfy { writer.leaves[$0].kind == .paragraph && writer.isBlank(writer.leaves[$0]) }
    }
}

/// A window inside `depth` containers, the innermost of which starts at leaf `container`.
private struct InnerWindow {
    var leaves: ClosedRange<Int>
    let depth: Int
    let container: Int
}

extension Writer {
    /// Leaves a top-level window may hold before `narrowed(_:groups:)` narrows it.
    static let narrowedWindowSize = 64

    /// `window`'s rewritten leaves re-read inside the containers they're deep in, rather than with the whole top-level
    /// block: an outline under one bullet is one block, re-read whole for a save of one edit (40,000 items: tens of
    /// milliseconds). Each leaf's window runs from the block before its own to the one after, as at the top level, at
    /// the depth past which its container is a few blocks long, strictly inside the list items above, whose indents
    /// come off its lines; what precedes and follows the window there was written as it was. `nil` where that can't be
    /// done exactly, leaving the window whole: the window at the first depth reaches its container's first or last
    /// block or lies in a quote, or a line lacks the prefixes (a lazy continuation) or holds a tab, whose columns
    /// stripping them could split.
    func narrowed(_ window: ClosedRange<Int>, groups top: WindowGroups) -> [VerificationWindow]? {
        guard window.count > Self.narrowedWindowSize else {
            return nil
        }
        // Each container's blocks, by depth and the container's first leaf, worked out once for all its rewritten leaves.
        var cache: [Int: [Int: WindowGroups]] = [0: [0: top]]
        var narrowed: [InnerWindow] = []
        for index in window where rewritten[index] {
            guard let inner = innerWindow(of: index, cache: &cache) else {
                return nil
            }
            // Windows of different depths are read apart, even where they meet: each is read whole either way.
            if let last = narrowed.last, last.leaves.upperBound >= inner.leaves.lowerBound - 1,
               last.depth == inner.depth, last.container == inner.container {
                narrowed[narrowed.count - 1].leaves = last.leaves.lowerBound...max(last.leaves.upperBound, inner.leaves.upperBound)
            } else {
                narrowed.append(inner)
            }
        }
        var windows: [VerificationWindow] = []
        for inner in narrowed {
            let start = windowStart(at: leaves[inner.leaves.lowerBound])
            let end = leaves[inner.leaves.upperBound].bodyRange.upperBound
            let frames = leaves[inner.leaves.lowerBound].containers.frames.prefix(inner.depth)
            // Only a definition leaf can be a note, or read as one an edit broke.
            let mayHoldNote = leaves[inner.leaves].contains { $0.kind.isDefinition }
            guard let text = Self.stripping(frames, from: output[start..<end], mayHoldNote: mayHoldNote) else {
                return nil
            }
            windows.append(VerificationWindow(leaves: inner.leaves, inside: (inner.depth, text)))
        }
        return windows
    }

    /// The window around rewritten leaf `index` inside its list items: at each depth in turn, within the container the
    /// last depth's block is, until one is no more than `narrowedWindowSize` leaves or the next would be inside a quote;
    /// `nil` where even the first can't lie strictly inside its container, or lies in a quote.
    private func innerWindow(of index: Int, cache: inout [Int: [Int: WindowGroups]]) -> InnerWindow? {
        let depth = leaves[index].containers.depth
        var run = leaves.indices
        var found: InnerWindow?
        for level in 0..<depth {
            let groups = cache[level, default: [:]][run.lowerBound] ?? WindowGroups(level: level, run: run, in: self)
            cache[level, default: [:]][run.lowerBound] = groups
            let group = Self.lastIndex(in: groups.starts, notAfter: index)
            if level > 0, case .quote = leaves[index].containers.frames[level - 1] {
                // Not past a quote: GFM reads no task box inside one, which its lines would show without the `>`.
                break
            }
            if level > 0 {
                // One block on each side, past blank ones, none of them the container's first or last.
                let lowerGroup = group > 0 ? groups.lastShowing(atOrBefore: group - 1, in: self) : -1
                let upperGroup = groups.nextShowing(atOrAfter: group + 1, in: self)
                guard lowerGroup >= 1, upperGroup + 1 < groups.starts.count else {
                    break
                }
                let window = groups.starts[lowerGroup]...(groups.starts[upperGroup + 1] - 1)
                found = InnerWindow(leaves: window, depth: level, container: run.lowerBound)
                if window.count <= Self.narrowedWindowSize {
                    break
                }
            }
            // The container this depth's block is, whose blocks the next depth splits.
            run = groups.range(ofGroup: group)
        }
        return found
    }

    /// `bytes`, whole lines inside the list items `frames` open (none of them opening there), without those items'
    /// indents: what the lines say inside them, read as a parse reads it. `nil` for a line lacking them, which would be
    /// read otherwise there (a lazy continuation), any tab, a quote among `frames`, or, where `mayHoldNote` and a
    /// footnote may open (`[^`), a line of spaces the indents leave empty: an empty line carries a note on where one
    /// with spaces ends it. A long block whose notes sit above such lines is then read whole on each save.
    static func stripping(
        _ frames: ArraySlice<ContainerFrame>,
        from bytes: ArraySlice<UInt8>,
        mayHoldNote: Bool = false
    ) -> [UInt8]? {
        guard !bytes.contains(9) else {
            return nil
        }
        let mayHoldNote = mayHoldNote && zip(bytes, bytes.dropFirst()).contains { $0 == UInt8(ascii: "[") && $1 == UInt8(ascii: "^") }
        var stripped: [UInt8] = []
        stripped.reserveCapacity(bytes.count)
        for line in lines(of: bytes) {
            var cursor = LineCursor(bytes: line.text, line: 0..<line.text.count)
            for frame in frames {
                switch frame {
                case .quote:
                    // Read without its `>`, a line could say more than in the quote (a task box).
                    return nil
                case .listItem(let item):
                    if cursor.indent >= item.contentIndent {
                        cursor.advance(columns: item.contentIndent)
                    } else if cursor.isBlankRest {
                        cursor.skipWhitespace()
                    } else {
                        return nil
                    }
                }
            }
            if mayHoldNote, !line.text.isEmpty, cursor.position == line.text.endIndex {
                return nil
            }
            stripped += line.text[cursor.position...]
            stripped += line.ending
        }
        return stripped
    }
}
