import Foundation

/// A large paragraph's or heading's display text as the parse read it, and the leaf it was read for.
struct ParsedText: Sendable {
    let range: Range<Int>
    let kind: LeafKind
    let containers: ContainerPath
    let text: String
}

extension MarkdownDocument {
    /// `leaf`'s display text as the parse read it, while that's still what reading it again would give: its content is
    /// read from the same source under the same prefixes, and the document still defines nothing, as when it was read.
    func parsedText(of leaf: Leaf) -> String? {
        guard !parsedTexts.isEmpty, references.isEmpty, let parsed = parsedTexts[leaf.id], parsed.kind == leaf.kind else {
            return nil
        }
        switch leaf.body {
        case .source(let range) where range == parsed.range && leaf.containers == parsed.containers:
            return parsed.text
        case let .moved(range, prefixedFor) where range == parsed.range && prefixedFor == parsed.containers:
            return parsed.text
        default:
            return nil
        }
    }

    /// Keeps the parse's `texts` only where no definition can change them (`parsedText(of:)`): after the footnotes' labels
    /// are read, which go in `references` too.
    mutating func keepParsedTexts(_ texts: [BlockID: ParsedText]) {
        parsedTexts = references.isEmpty ? texts : [:]
    }

    /// This document with `texts`, the parsed texts of `leaves`, which are its own leaves in order under other
    /// identities.
    func rekeyingParsedTexts(_ texts: [BlockID: ParsedText], from leaves: PersistentBTree<Leaf>) -> MarkdownDocument {
        guard !texts.isEmpty else {
            return self
        }
        var document = self
        for (old, new) in zip(leaves, self.leaves) {
            document.parsedTexts[new.id] = texts[old.id]
        }
        return document
    }
}
