import Foundation
import MarkneatKit

/// Source mode's text and the document it was written from, which carries the caret between the modes.
extension OpenDocument {
    package typealias SourceText = (text: String, document: MarkdownDocument)

    /// Source mode's text written out for the session's document of `generation` and reload `reloads`.
    struct PreparedSource {
        let generation: Int
        let reloads: Int
        let source: SourceText
    }

    /// The caret in the rendered view for source mode's caret at `location` (UTF-16 units into its text), through the
    /// document the text was loaded or committed as (`MarkdownDocument.position(atSourceOffset:)`), carried into
    /// `document` (the session's, which the rendered view takes up: with edits not saved yet, it holds blanks the text
    /// written from it lacks, `MarkdownDocument.position(of:in:endingRange:)`), or in that document when `nil`.
    func renderedCaret(forSourceLocation location: Int, in document: MarkdownDocument? = nil) -> DocumentPosition? {
        guard let baseline = sourceBaseline else {
            return nil
        }
        let text = editor.currentText()
        let utf16 = text.utf16
        var index = utf16.index(utf16.startIndex, offsetBy: min(max(location, 0), utf16.count))
        // Inside a surrogate pair there's no byte to name; the character it's part of starts before.
        while index > utf16.startIndex, index.samePosition(in: text.unicodeScalars) == nil {
            index = utf16.index(before: index)
        }
        guard let position = baseline.position(atSourceOffset: text.utf8.distance(from: text.utf8.startIndex, to: index)) else {
            return nil
        }
        return document.map { $0.position(of: position, in: baseline) } ?? position
    }

    /// Source mode's caret (UTF-16 units into its text) for the rendered view's caret at `caret`, through the document
    /// the text was loaded or committed as (`MarkdownDocument.sourceOffset(of:)`). `caret` counts in `document` (the
    /// rendered view's, which can hold blanks Markdown can't hold at a line's ends that the text written from it, and a
    /// save's re-based document, lack), or in that document when `nil`.
    func sourceLocation(of caret: DocumentPosition, in document: MarkdownDocument? = nil) -> Int? {
        guard let baseline = sourceBaseline,
              let byte = baseline.sourceOffset(of: document.map { baseline.position(of: caret, in: $0) } ?? caret) else {
            return nil
        }
        let text = editor.currentText()
        let utf8 = text.utf8
        var index = utf8.index(utf8.startIndex, offsetBy: min(max(byte, 0), utf8.count))
        while index > utf8.startIndex, index.samePosition(in: text.unicodeScalars) == nil {
            index = utf8.index(before: index)
        }
        return text.utf16.distance(from: text.utf16.startIndex, to: index)
    }

    /// The Markdown `document` stands for: its source as read, or, with edits not yet saved, written out afresh, and
    /// the document re-based on that text (`MarkdownSerializer`), whose leaves point into it.
    package nonisolated static func source(of document: MarkdownDocument, unsaved: Bool) -> SourceText {
        guard unsaved else {
            return (String(utf8: document.source.bytes), document)
        }
        let serialized = MarkdownSerializer.serialize(document, verifyingContext: false)
        return (String(utf8: serialized.bytes), serialized.document)
    }

    @concurrent
    static func sourceInBackground(of document: MarkdownDocument) async -> SourceText {
        source(of: document, unsaved: true)
    }

    /// Where block `id` starts in source mode's text, through the document the text was loaded or committed as.
    func sourceLocation(ofBlock id: BlockID, near leaf: Int) -> Int? {
        guard let baseline = sourceBaseline, let found = DocumentOutline.leaf(of: id, near: leaf, in: baseline) else {
            return nil
        }
        return sourceLocation(of: DocumentPosition(index: found, offset: 0))
    }
}
