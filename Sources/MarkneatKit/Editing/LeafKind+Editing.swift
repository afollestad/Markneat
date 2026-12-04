import Foundation

extension LeafKind {
    /// A link's or a footnote's definition, whose text an edit may make the other sort (`MarkdownDocument.definitionReason`).
    var isDefinition: Bool {
        self == .raw(.referenceDefinition) || self == .raw(.footnoteDefinition)
    }

    /// Whether a leaf of the kind, right under a note ending in paragraph text, could read as more of it: text a lazy
    /// line continues (a paragraph, a link's or a note's definition, a setext heading's text, a table's rows), a line that
    /// would underline it (`---`), or an HTML block that can't interrupt a paragraph (`<span>`). A blank line keeps each
    /// out.
    var mayContinueNoteText: Bool {
        switch self {
        case .paragraph, .raw(.referenceDefinition), .raw(.footnoteDefinition), .heading(_, .setext), .thematicBreak, .htmlBlock, .tableRow:
            true
        default:
            false
        }
    }

    /// Whether the kind holds text an edit can join onto, as opposed to a divider, a table row, or an empty container.
    public var holdsText: Bool {
        switch self {
        case .paragraph, .heading, .code, .raw, .htmlBlock, .frontMatter:
            true
        case .tableRow, .thematicBreak, .empty:
            false
        }
    }

    /// Whether the kind's text is inline Markdown (a paragraph's or heading's), as opposed to a text block's source.
    var holdsInlineText: Bool {
        switch self {
        case .paragraph, .heading:
            true
        case .code, .raw, .htmlBlock, .frontMatter, .tableRow, .thematicBreak, .empty:
            false
        }
    }

    /// Whether an edited leaf of this kind keeps the prefixes its lines were written with: a paragraph's or heading's,
    /// whose own syntax isn't in them.
    var keepsLinePrefixes: Bool {
        switch self {
        case .paragraph, .heading:
            true
        default:
            false
        }
    }
}
