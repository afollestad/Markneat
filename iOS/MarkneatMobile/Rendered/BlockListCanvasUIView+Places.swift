import MarkneatEditorCore
import MarkneatKit
import UIKit

/// The text input's places (`Place`) as offsets in the edited block's text and as find reads the document.
extension BlockListCanvasUIView {
    /// `range` as offsets in the edited block's text, when it's in that block.
    func local(_ range: UITextRange) -> NSRange? {
        guard let from = editedLocation(of: Place.of(range.start)), let upTo = editedLocation(of: Place.of(range.end)) else {
            return nil
        }
        return NSRange(location: from, length: max(upTo, from) - from)
    }

    /// `place` as a location in the edited block's text, when that block shows it: a segment's places count from its
    /// leaf's start, not its own, and reach as far as its text, a composition included, which the segments don't know of
    /// until it's committed.
    func editedLocation(of place: DocumentPosition) -> Int? {
        guard let block = editedBlock, let engine = list?.engine, let document = engine.document, place.index == editedLeaf else {
            return nil
        }
        let location = place.offset - engine.segmentBase(of: block)
        guard engine.segmented[document.leaves[place.index].id] != nil else {
            return min(max(location, 0), block.storage.length)
        }
        return location >= 0 && location <= block.storage.length ? location : nil
    }

    /// `range`, in the edited block's text, as places in its leaf.
    func places(ofEdited range: NSRange) -> PlaceRange? {
        guard let block = editedBlock, let leaf = editedLeaf, let base = list?.engine.segmentBase(of: block) else {
            return nil
        }
        return PlaceRange(in: leaf, NSRange(location: base + range.location, length: range.length), upstream: block.selectionIsUpstream)
    }

    /// The document's text across blocks, as find reads it, for ranges outside the edited block's.
    var documentText: DocumentText? {
        list.flatMap { list in list.engine.document.map { DocumentText($0, cache: list.engine.selectionTextCache) } }
    }

    /// `place`, an offset in what its block shows, in `text`.
    func offset(of place: DocumentPosition, in text: DocumentText) -> Int {
        guard let engine = list?.engine, place.index < text.document.leaves.count else {
            return text.length
        }
        let model = engine.modelPosition(ofShown: place)
        return text.start(ofLeaf: model.index) + min(max(model.offset, 0), text.document.leaves[model.index].summary.displayLength)
    }

    /// What leaf `leaf` shows: the edited block's text, unless that's one of its segments.
    func length(ofLeaf leaf: Int) -> Int {
        guard let engine = list?.engine else {
            return 0
        }
        if let block = editedBlock, leaf == editedLeaf, let document = engine.document, engine.segmented[document.leaves[leaf].id] == nil {
            return block.storage.length
        }
        return engine.shownLength(ofLeaf: leaf)
    }
}
