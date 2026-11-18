import AppKit
import MarkneatKit

/// Puts a copy on the pasteboard: Markdown as the plain text and as Markdown, the same Markdown as Markneat's own type
/// (which a paste back prefers over the HTML and rich text it would otherwise read), and HTML and rich text for other
/// apps, made only when one asks for them.
enum PasteboardWriter {
    static let fragmentType = NSPasteboard.PasteboardType("com.afollestad.markneat.fragment")
    /// The line break a copy ended right after, which its Markdown leaves out (`DocumentFragment.trailingBreak`), as
    /// written (`HardBreakStyle.written`): only Markneat's own paste puts it back.
    static let trailingBreakType = NSPasteboard.PasteboardType("com.afollestad.markneat.trailing-break")
    /// The definitions of the labels a copy's links name (`DocumentFragment.linkDefinitions(in:)`), which its Markdown
    /// holds only if they were copied too: only Markneat's own paste reads its links through them.
    static let linkDefinitionsType = NSPasteboard.PasteboardType("com.afollestad.markneat.link-definitions")
    static let markdownType = NSPasteboard.PasteboardType("net.daringfireball.markdown")
    /// Past this much Markdown, a copy offers no HTML or rich text: an app asking for them would wait on the main thread
    /// while they're made.
    static let richTextLimit = 4 * 1024 * 1024

    static func write(_ fragment: DocumentFragment, theme: EditorTheme, to pasteboard: NSPasteboard) {
        let bytes = fragment.markdown
        var markdown = String(utf8: bytes)
        // A copy ends where the selection did, not with the line ending every block is written with (`\r\n` too).
        while markdown.last?.isNewline == true {
            markdown.removeLast()
        }
        let item = NSPasteboardItem()
        item.setString(markdown, forType: .string)
        item.setString(markdown, forType: markdownType)
        item.setString(markdown, forType: fragmentType)
        if let trailingBreak = fragment.trailingBreak {
            item.setString(trailingBreak.written, forType: trailingBreakType)
        }
        let definitions = fragment.linkDefinitions(in: bytes)
        if !definitions.isEmpty {
            item.setString(definitions, forType: linkDefinitionsType)
        }
        if bytes.count <= richTextLimit {
            item.setDataProvider(RichTextProvider(document: fragment.document, theme: theme), forTypes: [.html, .rtf])
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    /// Text copied from a code block, which is its own literal text, and nothing richer.
    static func write(plainText text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

/// Reads a paste: Markneat's own copies as the Markdown they carry, other apps' HTML as what it formats
/// (`HTMLImporter`), and plain text as Markdown.
enum PasteboardReader {
    static let readableTypes: [NSPasteboard.PasteboardType] = [PasteboardWriter.fragmentType, .html, .string]

    static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: readableTypes) != nil
    }

    static func fragment(from pasteboard: NSPasteboard) -> DocumentFragment? {
        if let markdown = pasteboard.string(forType: PasteboardWriter.fragmentType) {
            let trailingBreak = pasteboard.string(forType: PasteboardWriter.trailingBreakType).flatMap(HardBreakStyle.init(written:))
            let definitions = pasteboard.string(forType: PasteboardWriter.linkDefinitionsType) ?? ""
            return DocumentFragment(markdown: markdown, trailingBreak: trailingBreak, definitions: definitions)
        }
        if let html = pasteboard.string(forType: .html), let fragment = HTMLImporter.fragment(from: html) {
            return fragment
        }
        guard let text = plainText(from: pasteboard), !text.isEmpty else {
            return nil
        }
        return DocumentFragment(markdown: text)
    }

    static func plainText(from pasteboard: NSPasteboard) -> String? {
        pasteboard.string(forType: .string)
    }
}

/// Makes a copy's HTML and rich text when an app pastes it. Its document is a snapshot, so edits since the copy don't
/// change what pastes.
private nonisolated final class RichTextProvider: NSObject, NSPasteboardItemDataProvider, Sendable {
    private let document: MarkdownDocument
    private let theme: EditorTheme

    init(document: MarkdownDocument, theme: EditorTheme) {
        self.document = document
        self.theme = theme
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        switch type {
        case .html:
            item.setString(HTMLRenderer.page(of: document), forType: .html)
        case .rtf:
            if let data = RichTextRenderer.rtf(of: document, theme: theme) {
                item.setData(data, forType: .rtf)
            }
        default:
            break
        }
    }
}
