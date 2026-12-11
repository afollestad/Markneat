import MarkneatKit

/// One mounted item: its view and what drawing its chrome needs.
package struct MountedBlock {
    package let view: any BlockTextHosting
    package var leaf: Int
    package let segment: Int
    /// The leaf's containers, which its chrome is drawn from: `mount` takes them up again, as an edit can change them
    /// without changing what the block shows.
    package var containers: ContainerPath
    /// The view's width, which every item of the same depth shares.
    package let width: CGFloat
    package var height: CGFloat
    /// The `generation` the view was filled in, or -1 when it's to be shown afresh (`BlockListEngine+RenderedBlocks.swift`).
    package var generation: Int
    /// Per container frame: whether the previous item sits in the same one (a quote's bar runs up through the gap), and
    /// whether this item opens it (a list item's marker goes beside it).
    package var continues: [Bool]
    package var opens: [Bool]
}

/// A rendered item's identity: its leaf and segment. The cache it keys is emptied whenever `generation` changes.
package struct RenderKey: Hashable {
    package let block: BlockID
    package let segment: Int

    package init(block: BlockID, segment: Int) {
        self.block = block
        self.segment = segment
    }
}

/// Places in a block counted in what its view shows, held as offsets in the model's text while the block is shown
/// afresh (`BlockListView.heldPlaces(inLeaf:of:)`).
package struct HeldPlaces {
    /// What the view showed.
    package let shown: String
    /// The list's selection, its ends in the block in the model's text.
    package var selection: DocumentSelection?
    /// The view's own selection, while it has the keyboard or had it last: where it started, and where it was moved to.
    package var own: (anchor: Int, focus: Int)?

    package init(shown: String) {
        self.shown = shown
    }
}
