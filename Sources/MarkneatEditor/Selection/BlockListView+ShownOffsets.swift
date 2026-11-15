import AppKit
import MarkneatKit

/// Offsets in a block's text as find and VoiceOver count them, in the model's text (`DocumentText`), and as the block's
/// view shows it, where a selection or caret counts. The two differ after a save, which re-bases the document on what it
/// wrote: that reads back without spaces Markdown can't hold at a line's ends, while the views, and renders made before
/// the save (`renderCache`), keep showing them (`reconcile`).
extension BlockListView {
    /// `position`, an offset in what its block's view shows, as an offset in the model's text.
    func modelPosition(ofShown position: DocumentPosition) -> DocumentPosition {
        guard let drift = shownDrift(ofLeaf: position.index) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: drift.modelOffset(ofShown: position.offset))
    }

    /// `position`, an offset in the model's text, as an offset in what its block's view shows: where the text after it
    /// shows, or for a range's end (`endingRange`), just past where the text before it shows, so a range takes in no
    /// space the view shows beyond its ends.
    func shownPosition(ofModel position: DocumentPosition, endingRange: Bool = false) -> DocumentPosition {
        guard let drift = shownDrift(ofLeaf: position.index) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: drift.shownOffset(ofModel: position.offset, endingRange: endingRange))
    }

    /// How leaf `leafIndex`'s view shows more text than its model holds; `nil` where it shows the same, or isn't mounted.
    /// A block can mount showing such spaces, from a render made before the save, so callers mount it before mapping.
    private func shownDrift(ofLeaf leafIndex: Int) -> ShownDrift? {
        guard let document, leafIndex >= 0, leafIndex < document.leaves.count, leafIndex < index.leafCount else {
            return nil
        }
        let leaf = document.leaves[leafIndex]
        guard segmented[leaf.id] == nil, let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view, view.isEditable,
              let storage = view.textStorage,
              // Only text the model lacks shifts offsets, and the view's text is read only then.
              Self.modelOffset(storage.length, in: view) > leaf.summary.displayLength else {
            return nil
        }
        // Worked out once for each text the view shows: highlighting find's matches asks for every one, on every scroll.
        if let known = shownDrifts[leaf.id], known.view === view, known.textVersion == view.textVersion {
            return known.drift
        }
        let drift = shownContent(of: view, kind: leaf.kind, storage: storage).flatMap { shown in
            ShownDrift(model: DocumentText(document).units(ofLeaf: leafIndex), shown: Array(PlainTextProjection.text(of: shown).utf16))
        }
        shownDrifts[leaf.id] = KnownDrift(view: view, textVersion: view.textVersion, drift: drift)
        return drift
    }
}

/// How a mounted block's view lines up with the document, worked out for the text it showed then.
struct KnownDrift {
    weak var view: TextBlockView?
    let textVersion: Int
    let drift: ShownDrift?
}

/// Where a block's model text shows in its view, which shows the same text with more in it (spaces a save dropped, or a
/// composition): each unit of the model's is matched to the first equal one shown after the one before it. A dropped
/// space can only swap places with another of the same run, with the same text either side; a composition's text can
/// match the text after it, which puts places in it off by its length until it's committed (find commits it first).
struct ShownDrift {
    /// Where the units the model lacks show, in increasing order.
    private let dropped: [Int]
    private let shownLength: Int

    /// `nil` unless `model` is `shown` with units left out.
    init?(model: [UInt16], shown: [UInt16]) {
        guard model.count < shown.count else {
            return nil
        }
        var dropped: [Int] = []
        var matched = 0
        for (place, unit) in shown.enumerated() {
            if matched < model.count, unit == model[matched] {
                matched += 1
            } else {
                dropped.append(place)
            }
        }
        guard matched == model.count else {
            return nil
        }
        self.dropped = dropped
        shownLength = shown.count
    }

    private var modelLength: Int {
        shownLength - dropped.count
    }

    /// How many of the model's units show before `offset`.
    func modelOffset(ofShown offset: Int) -> Int {
        var low = 0
        var high = dropped.count
        while low < high {
            let middle = (low + high) / 2
            if dropped[middle] < offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return min(max(offset, 0), shownLength) - low
    }

    func shownOffset(ofModel offset: Int, endingRange: Bool) -> Int {
        let offset = min(max(offset, 0), modelLength)
        if endingRange {
            return offset == 0 ? 0 : place(ofUnit: offset - 1) + 1
        }
        return offset == modelLength ? shownLength : place(ofUnit: offset)
    }

    /// Where the model's unit `unit` shows: each unit dropped at or before it moves it along one.
    private func place(ofUnit unit: Int) -> Int {
        var place = unit
        for drop in dropped {
            guard drop <= place else {
                break
            }
            place += 1
        }
        return place
    }
}
