import Testing

@testable import MarkneatKit

/// `rewriteContainers(in:_:)`, which writes a run of leaves back at once, against a leaf at a time through
/// `setContainers(at:_:)`: each leaf, the lists recorded as restructured, and the bytes saved must come out the same.
struct ContainerRewriteTests {
    /// Nested ordered lists, a loose item, a quote in an item, an item whose marker sits on its own line, and a list
    /// that ends the document.
    private static let markdown = """
        Intro.

        1. a
           1. x
           2. y
        2. b

           more b
        3. c
           > quoted
        -
          own line
        - d
          1. z

        """

    @Test
    func aRunRewrittenAtOnceChangesEachLeafAsOneAtATime() {
        let document = MarkdownParser.parse(SourceBuffer(Self.markdown))
        let count = document.leaves.count
        for transform in Self.transforms {
            for lower in 0..<count {
                for upper in (lower + 1)...count {
                    var atOnce = document
                    atOnce.rewriteContainers(in: lower..<upper, transform)
                    var oneByOne = document
                    Self.rewriteOneByOne(&oneByOne, in: lower..<upper, transform)
                    let context = "\(lower)..<\(upper)"
                    #expect(Self.described(atOnce) == Self.described(oneByOne), "\(context)")
                    #expect(atOnce.restructuredLists == oneByOne.restructuredLists, "\(context)")
                    #expect(atOnce.epilogue == oneByOne.epilogue, "\(context)")
                    #expect(MarkdownSerializer.serialize(atOnce).bytes == MarkdownSerializer.serialize(oneByOne).bytes, "\(context)")
                }
            }
        }
    }

    /// Every item in another list, numbered on by one; and the innermost container gone (a block lifted out of it).
    private static let transforms: [@Sendable ([ContainerFrame]) -> [ContainerFrame]] = [
        { frames in
            frames.map { frame in
                guard case .listItem(let item) = frame else {
                    return frame
                }
                var relisted = item.relisted(item.listID &+ 1_000, start: nil)
                if case let .ordered(start, number, delimiter) = relisted.marker {
                    relisted.marker = .ordered(start: start, number: number + 1, delimiter: delimiter)
                }
                return .listItem(relisted)
            }
        },
        { frames in Array(frames.dropLast()) }
    ]

    /// `rewriteContainers(in:_:)` as it was: one new path per distinct old one, each leaf whose path changes given it
    /// through `setContainers(at:_:)`, then the leaf after them told its predecessor changed.
    private static func rewriteOneByOne(
        _ document: inout MarkdownDocument,
        in range: Range<Int>,
        _ transform: ([ContainerFrame]) -> [ContainerFrame]
    ) {
        var paths: [ObjectIdentifier: (old: ContainerPath, new: ContainerPath)] = [:]
        var changed = false
        for index in range {
            let old = document.leaves[index].containers
            let new = paths[ObjectIdentifier(old)]?.new ?? ContainerPath(transform(old.frames))
            paths[ObjectIdentifier(old)] = (old, new)
            if new != old {
                document.setContainers(at: index, new)
                changed = true
            }
        }
        if changed {
            document.predecessorChanged(at: range.upperBound)
        }
    }

    private static func described(_ document: MarkdownDocument) -> [String] {
        document.leaves.map { leaf in
            let body = switch leaf.body {
            case .source(let range):
                "source \(range)"
            case let .moved(range, prefixedFor):
                "moved \(range) for \(prefixedFor.frames)"
            case .edited:
                "edited"
            }
            return "\(leaf.kind) \(leaf.containers.frames) \(body) \(leaf.trivia)"
        }
    }
}
