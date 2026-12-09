import Foundation

/// The front matter header's view of a document, and its edits (`FrontMatterEdit`).
extension MarkdownDocument {
    /// The front matter the header shows, or nil when the document has none or it shows as its YAML (`fitsHeader(_:)`,
    /// `FrontMatterFields(reading:)`).
    public func frontMatterFields() -> FrontMatterFields? {
        frontMatterText().flatMap(FrontMatterFields.init(reading:))
    }

    /// The front matter's text, fences included, when it's small enough to show as the header (`fitsHeader(_:)`).
    public func frontMatterText() -> String? {
        guard let leaf = leaves.first, leaf.kind == .frontMatter, Self.fitsHeader(leaf.summary), case .text(let text) = content(at: 0) else {
            return nil
        }
        return text
    }

    /// Applies `edit` to the front matter, making it when the document has none (a tag or field added). Front matter left
    /// with nothing stays, as `---` lines: Jekyll renders only a page that has them. Returns false, changing nothing,
    /// when the edit no longer applies or changes nothing.
    @discardableResult
    public mutating func editFrontMatter(_ edit: FrontMatterEdit) -> Bool {
        guard leaves.first?.kind == .frontMatter else {
            guard let text = FrontMatterFields.creating(edit) else {
                return false
            }
            insert([(kind: .frontMatter, content: .text(text))], at: 0, containers: .root)
            return true
        }
        guard let text = frontMatterFields()?.applying(edit) else {
            return false
        }
        replaceContent(at: 0, with: .text(text))
        return true
    }

    /// Whether front matter this size shows as the header: fewer lines than the editor splits a block at
    /// (`BlockRenderer.segmentLines`), so never a segmented one, and cheap to read.
    static func fitsHeader(_ summary: LeafSummary) -> Bool {
        summary.displayLength <= headerLengthLimit && summary.breaks < headerBreakLimit
    }

    static let headerLengthLimit = 16 * 1024
    static let headerBreakLimit = 400
}
