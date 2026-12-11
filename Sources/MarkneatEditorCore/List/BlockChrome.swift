/// What the canvas highlights: the list's text selection, or its selected blocks.
package enum SelectionHighlight: Equatable {
    case none
    case text([CGRect])
    case blocks(CGRect)

    package var rects: [CGRect] {
        switch self {
        case .none: []
        case .text(let rects): rects
        case .blocks(let rect): [rect]
        }
    }
}

/// One piece of container chrome, in canvas coordinates.
package enum BlockChrome: Equatable {
    case quoteBar(CGRect)
    /// A list marker, drawn to end at `trailing` with its baseline on the item's first line.
    case marker(String, trailing: CGFloat, baseline: CGFloat)
    /// A task item's box, which a click checks or unchecks: the item at `depth` in leaf `leaf`'s path.
    case checkbox(CGRect, checked: Bool, leaf: Int, depth: Int)
}
