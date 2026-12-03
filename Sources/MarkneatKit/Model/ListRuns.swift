import Foundation

/// A run of leaves' totals in the document's B-tree: their text (`LeafSummary`), where their list items open
/// (`ListRuns`), and how many are definitions or edited.
public struct LeafTreeSummary: BTreeSummary {
    public var content: LeafSummary
    var lists: ListRuns
    /// The run's link and footnote definition leaves, and its edited ones: an edit to a definition reads them again,
    /// visiting only the subtrees that hold one (`MarkdownDocument.definitionsChanged(readingLinks:readingFootnotes:)`),
    /// where walking every leaf of a 10 MB file took 1.6–10 ms a keystroke.
    var definitions: Int32 = 0
    var edited: Int32 = 0

    public var displayLength: Int { content.displayLength }
    public var words: Int { content.words }
    public var breaks: Int { content.breaks }

    public static let zero = LeafTreeSummary(content: .zero, lists: .zero)

    init(content: LeafSummary, lists: ListRuns, of leaf: Leaf? = nil) {
        self.content = content
        self.lists = lists
        if let leaf {
            definitions = leaf.isDefinition ? 1 : 0
            edited = leaf.isEdited ? 1 : 0
        }
    }

    public static func + (lhs: LeafTreeSummary, rhs: LeafTreeSummary) -> LeafTreeSummary {
        var sum = lhs
        sum += rhs
        return sum
    }

    public static func += (lhs: inout LeafTreeSummary, rhs: LeafTreeSummary) {
        lhs.content += rhs.content
        lhs.lists += rhs.lists
        lhs.definitions += rhs.definitions
        lhs.edited += rhs.edited
    }
}

/// Where a run of leaves opens list items and lists, at each of the first `depths` container depths, so the number an
/// ordered item shows comes from the B-tree in O(log n) for each run of its list's items
/// (`MarkdownDocument.shownNumber(ofItemAt:around:)`), not from a walk over the list: Return in a list of 40,000 items
/// took 37 ms recounting it.
///
/// A leaf opens an item at a depth where the leaf before it isn't in that item, and a list there where it isn't in that
/// list: what the leaf before holds decides it, not the leaf alone. So a run keeps its first and last leaves' items and
/// lists, and two runs side by side take back what the right one's first leaf seemed to open. The counts follow every
/// edit that way, with no flag on a leaf for each edit to keep up.
struct ListRuns: Sendable, Equatable {
    /// The container depths counted. A list nested deeper is counted by walking it (`walkedShownNumber`): lists nested
    /// that far are short.
    static let depths = 4

    /// A run's first or last leaf: its item and list at each depth where `inItem` has the bit, and nothing that counts
    /// at the others, so a run ending outside lists needn't clear them.
    private struct End {
        var items = SIMD4<UInt64>.zero
        var lists = SIMD4<UInt64>.zero
        var inItem: UInt8 = 0

        func matches(_ other: End) -> Bool {
            inItem == other.inItem && (0..<ListRuns.depths).allSatisfy { depth in
                inItem & (1 << depth) == 0 || items[depth] == other.items[depth] && lists[depth] == other.lists[depth]
            }
        }
    }

    private var first = End()
    private var last = End()
    /// How many of the run's leaves open an item, or a list, at each depth.
    private var itemOpenings = SIMD4<Int32>.zero
    private var listOpenings = SIMD4<Int32>.zero
    private var isEmpty = true

    static let zero = ListRuns()

    private init() {}

    /// One leaf in `containers`: it opens every item and list it's in, until a run before it says otherwise.
    init(_ containers: ContainerPath) {
        add(containers)
    }

    /// `self += ListRuns(containers)`, without building that one-leaf run: a B-tree node adds each of its leaves this
    /// way whenever one of them changes (`Leaf.add(_:to:)`).
    mutating func add(_ containers: ContainerPath) {
        var end = End()
        var items = SIMD4<Int32>.zero
        for (depth, frame) in containers.frames.prefix(Self.depths).enumerated() {
            if case .listItem(let item) = frame {
                end.items[depth] = item.itemID
                end.lists[depth] = item.listID
                end.inItem |= 1 << depth
                items[depth] = 1
            }
        }
        guard !isEmpty else {
            first = end
            last = end
            itemOpenings = items
            listOpenings = items
            isEmpty = false
            return
        }
        var lists = items
        let shared = last.inItem & end.inItem
        if shared != 0 {
            for depth in 0..<Self.depths where shared & (1 << depth) != 0 {
                if last.items[depth] == end.items[depth] {
                    items[depth] = 0
                }
                if last.lists[depth] == end.lists[depth] {
                    lists[depth] = 0
                }
            }
        }
        itemOpenings &+= items
        listOpenings &+= lists
        if end.inItem == 0 {
            last.inItem = 0
        } else {
            last = end
        }
    }

    /// How many of the run's leaves open an item at `depth` (below `depths`).
    func itemOpenings(atDepth depth: Int) -> Int {
        Int(itemOpenings[depth])
    }

    /// How many of the run's leaves open a run of a list's items at `depth` (below `depths`).
    func listOpenings(atDepth depth: Int) -> Int {
        Int(listOpenings[depth])
    }

    static func + (lhs: ListRuns, rhs: ListRuns) -> ListRuns {
        var sum = lhs
        sum += rhs
        return sum
    }

    static func += (lhs: inout ListRuns, rhs: ListRuns) {
        guard !rhs.isEmpty else {
            return
        }
        guard !lhs.isEmpty else {
            lhs = rhs
            return
        }
        let shared = lhs.last.inItem & rhs.first.inItem
        if shared != 0 {
            for depth in 0..<depths where shared & (1 << depth) != 0 {
                // Identities are the document's own, so the same one at a depth is the same item, or list, there.
                if lhs.last.items[depth] == rhs.first.items[depth] {
                    lhs.itemOpenings[depth] -= 1
                }
                if lhs.last.lists[depth] == rhs.first.lists[depth] {
                    lhs.listOpenings[depth] -= 1
                }
            }
        }
        lhs.itemOpenings &+= rhs.itemOpenings
        lhs.listOpenings &+= rhs.listOpenings
        if rhs.last.inItem == 0 {
            lhs.last.inItem = 0
        } else {
            lhs.last = rhs.last
        }
    }

    static func == (lhs: ListRuns, rhs: ListRuns) -> Bool {
        lhs.isEmpty == rhs.isEmpty && lhs.itemOpenings == rhs.itemOpenings && lhs.listOpenings == rhs.listOpenings
            && lhs.first.matches(rhs.first) && lhs.last.matches(rhs.last)
    }
}
