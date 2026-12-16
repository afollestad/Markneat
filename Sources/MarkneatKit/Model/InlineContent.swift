import Foundation

/// A block's inline content as the editor shows it: display text plus style spans over it, in UTF-16 offsets so they
/// map one-to-one onto an attributed string.
///
/// Markdown syntax never appears in `text`; it lives in the spans (and in `origins`, for the exact source of runs the
/// user hasn't touched). Special characters stand in for non-text content:
/// - `" "` covered by a `.softBreak` span: a line break in the source that renders as a space;
/// - `"\u{2028}"` covered by a `.hardBreak` span: a line break inside the paragraph;
/// - `"\u{FFFC}"` covered by an `.image` span: an inline image;
/// - `"\u{FFFC}"` covered by a `.footnoteReference` span: a footnote's marker.
public struct InlineContent: Sendable, Hashable {
    public var text: String
    /// Sorted by `range.lowerBound`; ranges may nest or overlap.
    public var spans: [InlineSpan]
    /// Runs whose source is known exactly, sorted and non-overlapping. Serializing an edited block reuses an origin's
    /// source verbatim, so untouched runs keep their exact syntax (`__bold__` stays `__bold__`).
    public var origins: [InlineOrigin]

    public init(text: String = "", spans: [InlineSpan] = [], origins: [InlineOrigin] = []) {
        self.text = text
        self.spans = spans
        self.origins = origins
    }

    public static let empty = InlineContent()

    /// The length of `text` in UTF-16 code units, the unit every span range uses.
    public var length: Int { text.utf16.count }
}

public struct InlineSpan: Sendable, Hashable {
    public var range: Range<Int>
    public var style: InlineStyle

    public init(_ range: Range<Int>, _ style: InlineStyle) {
        self.range = range
        self.style = style
    }
}

public enum InlineStyle: Sendable, Hashable {
    case strong(Delimiter)
    case emphasis(Delimiter)
    case strikethrough(Delimiter)
    /// Code text; `backticks` is the fence length the source used.
    case code(backticks: Int)
    /// `<u>` or `<ins>`: the name, or the opening tag as written when it has attributes.
    case underline(tag: String)
    // Boxed: copied once a span with each keystroke past it, a link's four strings would each be retained.
    indirect case link(LinkSpec)
    indirect case image(ImageSpec)
    case softBreak
    case hardBreak(HardBreakStyle)
    /// A reference to a footnote the document defines, `[^label]`, covering one U+FFFC as an image does: one unit that
    /// never stretches, joins a neighboring span or holds another. `label` is as written, without the caret. One naming
    /// a label nothing defines is text.
    case footnoteReference(label: String)
    /// Source shown literally, such as an HTML tag the editor doesn't render.
    case raw
}

/// How a style was written, so serializing keeps the author's choice.
public enum Delimiter: Sendable, Hashable {
    case asterisk
    case underscore
    /// `~` or `~~`.
    case tilde(count: Int)
    /// An HTML tag pair such as `<strong>` or `<em>`: the tag's name, or its opening tag as written when that has
    /// attributes.
    case html(tag: String)
}

public enum HardBreakStyle: Sendable, Hashable {
    /// A trailing `\`, which Markneat writes for new line breaks.
    case backslash
    /// Two or more trailing spaces.
    case spaces
    /// An HTML `<br>` tag, as written.
    case html(String)
}

public struct LinkSpec: Sendable, Hashable {
    public enum Form: Sendable, Hashable {
        /// `[text](destination "title")`.
        case inline
        /// `[text][label]`, `[text][]`, or `[text]`, resolved through a reference definition.
        case reference(label: String)
        /// `<https://…>`, or a bare URL GFM links automatically.
        case autolink
        /// An HTML `<a href>` tag.
        case html
    }

    public var destination: String
    public var title: String?
    public var form: Form
    /// An HTML link's `<a …>` tag as written, so attributes beyond `href` and `title` (`name`, `target`) survive an
    /// edit of its text.
    public var htmlTag: String?

    public init(destination: String, title: String? = nil, form: Form = .inline, htmlTag: String? = nil) {
        self.destination = destination
        self.title = title
        self.form = form
        self.htmlTag = htmlTag
    }

    /// For a link showing its own address, what it adds to the text it shows to make its destination: nothing
    /// (`https://…`), `http://` (a `www.` link), or `mailto:` (an address). `nil` for a link whose text says something
    /// else, or nothing. The save check treats these links apart (`InlineSignature.selfLinks`), and an autolink edited
    /// into another address takes its destination along (`InlineContent.followingAutolinks(typed:replacing:)`).
    func ownAddressScheme(showing shown: String) -> String? {
        shown.isEmpty ? nil : ["", "http://", "mailto:"].first { $0 + shown == destination }
    }
}

public struct ImageSpec: Sendable, Hashable {
    public var source: String
    public var alt: String
    public var title: String?
    /// An explicit size from an `<img width height>` tag.
    public var width: Int?
    public var height: Int?
    /// The full `<img>` tag when the image was written as HTML, so a resize edits it in place.
    public var htmlTag: String?

    public init(source: String, alt: String, title: String? = nil, width: Int? = nil, height: Int? = nil, htmlTag: String? = nil) {
        self.source = source
        self.alt = alt
        self.title = title
        self.width = width
        self.height = height
        self.htmlTag = htmlTag
    }
}

/// A display run whose exact source is known.
public struct InlineOrigin: Sendable, Hashable {
    public var displayRange: Range<Int>
    /// The run's Markdown source, for example `__bold__` for the display text `bold`.
    public var source: String

    public init(displayRange: Range<Int>, source: String) {
        self.displayRange = displayRange
        self.source = source
    }
}
