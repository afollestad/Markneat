import Foundation

/// A page's footnotes as HTML: the numbers its markers show, and, in a page that links them, where each marker and note
/// leads. The markup is cmark-gfm's, which GitHub writes, so what reads GitHub's footnotes reads these, but for the
/// addresses: `fn-3` is the third note, `fnref-3` the first marker naming it and `fnref-3-2` the next, by number and
/// never by label, so nothing a note wrote reaches an attribute (`HTMLRenderer.Markup.inert`).
///
/// It counts markers as they're written, to tell one naming a note from the next: make one for each page, and write
/// the text before the notes.
final class FootnoteLinks {
    /// The rule that parts the notes from the text, where no style sheet does: left out after a rule the text ends in,
    /// which a writer put above their notes for the same (`HTMLRenderer.endsInRule`).
    static let separator = "<hr class=\"footnotes-sep\">\n"
    static let sectionOpening = "<section class=\"footnotes\" data-footnotes>\n<ol>\n"
    static let sectionClosing = "</ol>\n</section>\n"

    private let gathered: FootnoteNotes
    /// Whether markers and notes link to each other. A copy's don't: pasted, their addresses would be another page's.
    private let isLinked: Bool
    /// How many markers naming each note, by its number, are written so far.
    private var written: [Int: Int] = [:]

    init(_ gathered: FootnoteNotes, isLinked: Bool) {
        self.gathered = gathered
        self.isLinked = isLinked
    }

    var notes: [FootnoteNotes.Note] {
        gathered.notes
    }

    /// The marker `style` stands for, as its note's number; `nil` for any other style, and for a marker whose note the
    /// page doesn't show, which stays its source.
    func marker(for style: InlineStyle) -> String? {
        guard case .footnoteReference(let label) = style, let number = gathered.number(of: label) else {
            return nil
        }
        guard isLinked else {
            return "<sup class=\"footnote-ref\">\(number)</sup>"
        }
        let count = written[number, default: 0] + 1
        written[number] = count
        let address = "fnref-" + Self.suffix(number, count)
        return "<sup class=\"footnote-ref\"><a href=\"#fn-\(number)\" id=\"\(address)\" data-footnote-ref>\(number)</a></sup>"
    }

    /// `note`'s list item around `blocks`, its blocks' HTML, with a link back to each marker naming it: at the end of
    /// its last paragraph, as cmark-gfm puts them, or after a note that ends otherwise.
    func item(for note: FootnoteNotes.Note, blocks: String, endsInParagraph: Bool) -> String {
        // A copy's notes link nowhere. (Only a copy shows a note nothing names.)
        guard isLinked else {
            return "<li>\n" + blocks + "</li>\n"
        }
        let links = (0..<note.references).map { index in
            let suffix = Self.suffix(note.number, index + 1)
            let ordinal = index == 0 ? "" : "<sup class=\"footnote-ref\">\(index + 1)</sup>"
            return "<a href=\"#fnref-\(suffix)\" class=\"footnote-backref\" data-footnote-backref data-footnote-backref-idx=\"\(suffix)\""
                + " aria-label=\"Back to reference \(suffix)\">\u{21A9}\u{FE0E}\(ordinal)</a>"
        }.joined(separator: " ")
        var body = blocks
        let paragraphEnd = "</p>\n"
        if endsInParagraph, body.hasSuffix(paragraphEnd) {
            body.insert(contentsOf: " " + links, at: body.index(body.endIndex, offsetBy: -paragraphEnd.count))
        } else {
            body += links + "\n"
        }
        return "<li id=\"fn-\(note.number)\">\n" + body + "</li>\n"
    }

    /// What tells the `count`th marker naming note `number` from the others: the number, then its count past the first.
    private static func suffix(_ number: Int, _ count: Int) -> String {
        count == 1 ? "\(number)" : "\(number)-\(count)"
    }
}
