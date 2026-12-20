import Foundation

/// A note as blocks to read on a screen that hosts no editor (the watch): what the editor shows, flattened.
///
/// Lists and quotes are each block's `containers`, tables are whole, footnotes follow the text numbered as
/// `FootnoteNotes` numbers them, and an image in a paragraph's text is a block of its own between the text around it.
/// Inline styles are Foundation's (`inlinePresentationIntent`, `link`) plus `ReadingUnderline` and `ReadingFootnote`.
public struct NoteReading: Sendable {
    public let blocks: [ReadingBlock]

    /// `document` read through, which takes as long as the document is big: call it off the main thread.
    public init(_ document: MarkdownDocument) {
        var reader = BlockReader()
        reader.read(document)
        blocks = reader.blocks
    }

    /// The first block showing the leaf at `leaf`, as an outline's heading names it.
    public func block(showing leaf: Int) -> ReadingBlock? {
        blocks.first { $0.leaf == leaf }
    }

    /// A link's destination as written, from the `link` its text carries, which no system opener can follow: read every
    /// one back here, for `LinkTarget(destination:document:)`.
    public static func destination(of link: URL) -> String {
        link.relativeString.removingPercentEncoding ?? link.relativeString
    }
}

public struct ReadingBlock: Sendable, Identifiable {
    /// Its place in the reading.
    public let id: Int
    /// The index of the document's leaf it shows; `nil` for a footnote's blocks, which show no leaf of the text.
    public let leaf: Int?
    /// The quotes and list items it sits in, outermost first: its leaf's container frames, one for one, come first.
    public let containers: [ReadingContainer]
    /// Where and which way an HTML block's element lays it out.
    public let alignment: HTMLDisplay.Alignment
    /// An element's `dir`, else text's first letter's way (the last text's without one); `natural` for what isn't text.
    public let direction: HTMLDisplay.Direction
    public let content: ReadingContent
}

public enum ReadingContainer: Sendable, Hashable {
    case quote
    /// A list item or footnote; its marker on the item's first block only.
    case item(ReadingMarker?)
}

public enum ReadingMarker: Sendable, Hashable {
    /// A bullet, by how many lists it sits in beyond the first, ordered ones too, whose glyph a reader varies.
    case bullet(depth: Int)
    /// An ordered item's number, as Markdown counts it from its list's first, and its delimiter: `3.`.
    case number(String)
    case task(checked: Bool)
    /// A footnote's number, the one its markers show.
    case footnote(Int)
}

public enum ReadingContent: Sendable {
    case paragraph(AttributedString)
    case heading(AttributedString, level: Int)
    case image(ReadingImage)
    case code(ReadingCode)
    case table(ReadingTable)
    case divider
    case frontMatter(ReadingFrontMatter)
    /// Text the editor shows as written.
    case source(String)
}

public struct ReadingImage: Sendable, Hashable {
    /// As written (`ImageReference(source:relativeTo:)` resolves it).
    public let source: String
    public let alt: String
    /// Where a link around the image leads, as written.
    public let link: String?
}

public struct ReadingCode: Sendable, Hashable {
    public let text: String
    public let language: String?
    /// `CodeTokenizer`'s, for its known languages.
    public let tokens: [CodeToken]
}

public struct ReadingTable: Sendable, Hashable {
    /// The header row's cells first, then each body row's.
    public let rows: [[AttributedString]]
    public let alignments: [TableShape.Alignment]
}

public struct ReadingFrontMatter: Sendable, Hashable {
    public struct Field: Sendable, Hashable {
        public let name: String
        public let value: String
    }

    public let tags: [String]
    public let fields: [Field]
}

/// A reading's `<u>` or `<ins>`.
public enum ReadingUnderline: AttributedStringKey {
    public typealias Value = Bool
    public static let name = "MarkneatUnderline"
}

/// A reading's footnote marker, showing its number.
public enum ReadingFootnote: AttributedStringKey {
    public typealias Value = Int
    public static let name = "MarkneatFootnote"
}
