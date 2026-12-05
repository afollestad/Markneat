import Foundation

/// The labels of the notes a paste brings, kept apart from those the document it lands in already defines.
extension DocumentFragment {
    /// The fragment with each note it defines under a label `destination` defines too given a label neither has, its
    /// markers and the notes naming it following: pasted as written, the second definition of a label defines nothing,
    /// and its markers would show the destination's note. A number takes the next above every number on both sides, any
    /// other label `-2`, `-3`, and so on (`freeLabel(like:among:)`). A marker whose note the fragment doesn't hold keeps
    /// its label, and names the destination's note of that label, as text typed there would. So does a note the fragment
    /// starts with, `exceptFirst`: one that will join text before the paste, where it's text too, and a new label would
    /// be one nothing defines.
    func renamingFootnotes(definedIn destination: ReferenceTable, exceptFirst: Bool = false) -> DocumentFragment {
        guard !destination.footnotes.isEmpty else {
            return self
        }
        var own: [(key: String, label: String)] = []
        var taken = destination.footnotes
        document.leaves.forEach(holding: \.definitions) { index, leaf in
            for label in document.footnoteLabels(of: leaf).map({ String(utf8: $0) }) {
                let key = ReferenceTable.footnoteKey(for: label)
                taken.insert(key)
                if !exceptFirst || index > 0 {
                    own.append((key, label))
                }
            }
        }
        var renamed: [String: String] = [:]
        for (key, label) in own where destination.footnotes.contains(key) && renamed[key] == nil {
            let new = Self.freeLabel(like: label, among: taken)
            renamed[key] = new
            taken.insert(ReferenceTable.footnoteKey(for: new))
        }
        guard !renamed.isEmpty else {
            return self
        }
        var document = document
        let keys = Set(renamed.keys)
        for (index, leaf) in self.document.leaves.enumerated() {
            guard leaf.isDefinition || self.document.namesFootnote(keys, in: leaf, words: nil) else {
                continue
            }
            let content = self.document.content(at: index)
            let relabelled: LeafContent = if leaf.isDefinition, case .text(let text) = content {
                .text(Self.relabelingFootnotes(in: text, renamed))
            } else {
                content.relabelingFootnotes { renamed[ReferenceTable.footnoteKey(for: $0)] }
            }
            if relabelled != content {
                // The labels are read once the fragment settles (`settlingFootnotes(into:bringingOwn:)`), or as it lands.
                document.replaceContent(at: index, with: relabelled, keepingPrefixes: true, rereadingDefinitions: false)
            }
        }
        return DocumentFragment(document: document, trailingBreak: trailingBreak, edges: edges, origin: origin)
    }

    /// A label no key of `taken` answers to, for a note labelled `label`: the next number above every number taken, or
    /// the label with the first `-2`, `-3`, … that's free. One already ending so, after a label that's taken too
    /// (`note-2`, a copy of `note`'s), counts on from its start (`note-3`) rather than `note-2-2`; `covid-19` alone is
    /// a label of its own.
    private static func freeLabel(like label: String, among taken: Set<String>) -> String {
        func number(_ text: Substring) -> Int? {
            text.utf8.allSatisfy { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") } ? Int(text) : nil
        }
        if number(label[...]) != nil, let top = taken.compactMap({ number($0.dropFirst()) }).max(), top < Int.max {
            return String(top + 1)
        }
        var base = label
        if let dash = label.lastIndex(of: "-"), number(label[label.index(after: dash)...]) != nil,
           taken.contains(ReferenceTable.footnoteKey(for: String(label[..<dash]))) {
            base = String(label[..<dash])
        }
        var suffix = 2
        while taken.contains(ReferenceTable.footnoteKey(for: "\(base)-\(suffix)")) {
            suffix += 1
        }
        return "\(base)-\(suffix)"
    }

    /// `text`, a definition leaf's, with every `[^label]` whose key `renamed` holds written with its new label: the
    /// definitions' own openings and the notes they name. One in code, or escaped, is renamed too, where at worst it
    /// names the note its text meant.
    private static func relabelingFootnotes(in text: String, _ renamed: [String: String]) -> String {
        var units = Array(text.utf16)
        for (range, label) in InlineContent.footnoteTexts(in: units).reversed() {
            if let new = renamed[ReferenceTable.footnoteKey(for: label)] {
                units.replaceSubrange((range.lowerBound + 2)..<(range.upperBound - 1), with: Array(new.utf16))
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}
