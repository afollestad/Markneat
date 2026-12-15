import MarkneatKit

/// What blocks of each kind take and show.
extension BlockListEngine {
    package var imageContext: ImageContext {
        ImageContext(store: imageStore, directory: imageDirectory, allowsRemote: allowsRemoteImages, goneImages: goneImages)
    }

    /// Whether `kind` takes typing: inline text, text blocks, and a table's header and body rows (in their cells) do;
    /// a table's delimiter row and a divider show no text.
    package static func isEditable(_ kind: LeafKind) -> Bool {
        switch kind {
        case .paragraph, .heading, .empty, .code, .raw, .htmlBlock, .frontMatter:
            true
        case .tableRow(let row):
            row.role != .delimiter
        case .thematicBreak:
            false
        }
    }

    package static func isInline(_ kind: LeafKind) -> Bool {
        switch kind {
        case .paragraph, .heading, .empty:
            true
        default:
            false
        }
    }

    /// Whether a block of `kind` can show images: inline text, and HTML and footnotes rendered.
    package static func mayHoldImages(_ kind: LeafKind) -> Bool {
        switch kind {
        case .paragraph, .heading, .htmlBlock, .tableRow, .raw(.footnoteDefinition):
            true
        default:
            false
        }
    }

    /// The widest an image in a block `width` points wide shows: a table row's, no wider than its widest column.
    package static func imageWidth(in table: TableRowLook?, width: CGFloat) -> CGFloat {
        table?.layout.columns.max() ?? width
    }
}
