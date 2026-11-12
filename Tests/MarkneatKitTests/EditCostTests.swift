import Foundation
import Testing

@testable import MarkneatKit

/// An edit's cost doesn't grow with the document: with a snapshot alive (as find or autosave keeps one), a keystroke or
/// a Return at the very first block copies only the B-tree nodes on its path, sharing every other with the snapshot.
struct EditCostTests {
    private static let document: MarkdownDocument = {
        let paragraphs = (0..<300_000).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        return MarkdownParser.parse(SourceBuffer(paragraphs + "\n"))
    }()

    @Test
    func aKeystrokeAtTheFirstBlockCopiesOnlyItsPath() {
        var document = Self.document
        let snapshot = document
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "Paragraph 0, edited.")))
        #expect(Self.unshared(document, snapshot) <= 2)
    }

    @Test
    func aReturnAtTheFirstBlockCopiesOnlyItsPath() {
        var document = Self.document
        let snapshot = document
        document.split(at: DocumentPosition(index: 0, offset: 4))
        #expect(document.leaves.count == snapshot.leaves.count + 1)
        #expect(Self.unshared(document, snapshot) <= 3)
    }

    /// Leaf nodes in `document`'s tree that `snapshot` doesn't share.
    private static func unshared(_ document: MarkdownDocument, _ snapshot: MarkdownDocument) -> Int {
        leafNodes(of: document.leaves).subtracting(leafNodes(of: snapshot.leaves)).count
    }

    private static func leafNodes(of tree: PersistentBTree<Leaf>) -> Set<ObjectIdentifier> {
        var identities: Set<ObjectIdentifier> = []
        var stack = [tree.root]
        while let node = stack.popLast() {
            if node.isLeaf {
                identities.insert(ObjectIdentifier(node))
            } else {
                stack.append(contentsOf: node.children)
            }
        }
        return identities
    }
}
