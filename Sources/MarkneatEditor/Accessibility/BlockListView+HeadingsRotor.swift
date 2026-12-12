import AppKit
import MarkneatKit

/// VoiceOver's Headings rotor, over every heading in the document, not only those on screen.
extension BlockListView: NSAccessibilityCustomRotorItemSearchDelegate {
    public func rotor(
        _ rotor: NSAccessibilityCustomRotor,
        resultFor searchParameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let document = engine.document else {
            return nil
        }
        let text = DocumentText(document)
        let forward = searchParameters.searchDirection == .next
        let from = searchStart(after: searchParameters.currentItem, forward: forward, in: text)
        let filter = searchParameters.filterString
        guard let found = Self.heading(after: from, forward: forward, in: document, matching: filter) else {
            return nil
        }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: canvas)
        result.targetRange = NSRange(location: text.start(ofLeaf: found), length: engine.length(ofLeaf: found))
        result.customLabel = text.text(ofLeaf: found)
        return result
    }

    /// The leaf a heading search goes on from, exclusive: past the heading VoiceOver last went to, or from a place in the
    /// text (the caret's), where a heading starting there comes next and one it's inside came before. VoiceOver starts
    /// its list with an item that names no element (a range at the text's start), meaning the document's end it goes from.
    private func searchStart(after item: NSAccessibilityCustomRotor.ItemResult?, forward: Bool, in text: DocumentText) -> Int {
        let count = text.document.leaves.count
        guard let item, item.targetElement != nil, item.targetRange.location != NSNotFound,
              let (leafIndex, start) = text.leaf(containing: item.targetRange.location) else {
            return forward ? -1 : count
        }
        let range = item.targetRange
        let length = engine.length(ofLeaf: leafIndex)
        // A range from a heading's start is its result, as long as it was when found (an edit since can change that); an
        // empty heading's result is where a caret in it would be: it came before too.
        if case .heading = text.document.leaves[leafIndex].kind, range.location == start, range.length > 0 || length == 0 {
            return leafIndex
        }
        if forward {
            return range.location == start ? leafIndex - 1 : leafIndex
        }
        return range.location > start ? leafIndex + 1 : leafIndex
    }

    /// The first heading past leaf `from`, going `forward` or back, whose text holds `filter` (any, when it's empty),
    /// read a run of leaves at a time.
    static func heading(after from: Int, forward: Bool, in document: MarkdownDocument, matching filter: String) -> Int? {
        let count = document.leaves.count
        let chunk = 512
        var next = forward ? from + 1 : from - 1
        while forward ? next < count : next >= 0 {
            let range = forward ? next..<min(next + chunk, count) : max(next - chunk + 1, 0)..<(next + 1)
            let leaves = document.leaves.elements(in: range)
            for offset in forward ? Array(leaves.indices) : leaves.indices.reversed() {
                guard case .heading = leaves[offset].kind else {
                    continue
                }
                let index = range.lowerBound + offset
                if filter.isEmpty || DocumentText(document).text(ofLeaf: index).localizedCaseInsensitiveContains(filter) {
                    return index
                }
            }
            next = forward ? range.upperBound : range.lowerBound - 1
        }
        return nil
    }
}
