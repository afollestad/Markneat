import AppKit
import MarkneatKit

/// One mounted item: its view and what drawing its chrome needs.
struct MountedBlock {
    let view: TextBlockView
    var leaf: Int
    let segment: Int
    /// The leaf's containers, which its chrome is drawn from: `mount` takes them up again, as an edit can change them
    /// without changing what the block shows.
    var containers: ContainerPath
    /// The view's width, which every item of the same depth shares.
    let width: CGFloat
    var height: CGFloat
    /// The `generation` the view was filled in, or -1 when it's to be shown afresh (`BlockListView+RenderedBlocks.swift`).
    var generation: Int
    /// Per container frame: whether the previous item sits in the same one (a quote's bar runs up through the gap), and
    /// whether this item opens it (a list item's marker goes beside it).
    var continues: [Bool]
    var opens: [Bool]
}

/// A rendered item's identity: its leaf and segment. The cache it keys is emptied whenever `generation` changes.
struct RenderKey: Hashable {
    let block: BlockID
    let segment: Int
}
