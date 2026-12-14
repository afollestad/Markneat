import Foundation
import MarkneatKit
import UniformTypeIdentifiers

/// A pasteboard as the editor reads and writes it, by type identifier.
package protocol EditorPasteboard: AnyObject {
    func string(ofType type: String) -> String?
    func data(ofType type: String) -> Data?
    /// Whether it holds any of `types`, read without their data.
    func holds(anyOf types: [String]) -> Bool
    /// The images it holds rather than text, or `nil`.
    func images() -> [ImageImport]?
    /// Whether `images()` finds any, read without their data: iOS asks the person before an app reads another's.
    var holdsImages: Bool { get }
    /// Replaces what it holds with `item`.
    func write(_ item: PasteboardItem)
}

/// One pasteboard item: its strings and data now, and `lazy`'s types made only when an app asks for them.
package struct PasteboardItem {
    package var strings: [(type: String, value: String)] = []
    package var data: [(type: String, value: Data)] = []
    package var lazy: RichTextCopy?
}

/// Puts a copy on the pasteboard: Markdown as the plain text and as Markdown, the same Markdown as Markneat's own type
/// (which a paste back prefers over the HTML and rich text it would otherwise read), and HTML and rich text for other
/// apps, made only when one asks for them.
package enum PasteboardWriter {
    package static let plainTextType = UTType.utf8PlainText.identifier
    nonisolated package static let htmlType = UTType.html.identifier
    nonisolated package static let rtfType = UTType.rtf.identifier
    package static let fragmentType = "com.afollestad.markneat.fragment"
    /// The line break a copy ended right after, which its Markdown leaves out (`DocumentFragment.trailingBreak`), as
    /// written (`HardBreakStyle.written`): only Markneat's own paste puts it back.
    package static let trailingBreakType = "com.afollestad.markneat.trailing-break"
    /// The definitions of the labels a copy's links name (`DocumentFragment.linkDefinitions(in:)`), which its Markdown
    /// holds only if they were copied too: only Markneat's own paste reads its links through them.
    package static let linkDefinitionsType = "com.afollestad.markneat.link-definitions"
    /// What else a copy's Markdown loses at its ends (`DocumentFragment.edges`), as JSON: only Markneat's own paste puts
    /// it back, and its plain text paste the blanks.
    package static let edgesType = "com.afollestad.markneat.edges"
    package static let markdownType = "net.daringfireball.markdown"
    /// Past this much Markdown, a copy offers no HTML or rich text: an app asking for them would wait on the main thread
    /// while they're made.
    package static let richTextLimit = 4 * 1024 * 1024

    package static func write(_ fragment: DocumentFragment, theme: EditorTheme, to pasteboard: any EditorPasteboard) {
        let bytes = fragment.markdown
        var markdown = String(utf8: bytes)
        // A copy ends where the selection did, not with the line ending every block is written with (`\r\n` too).
        while markdown.last?.isNewline == true {
            markdown.removeLast()
        }
        var item = PasteboardItem()
        item.strings = [(plainTextType, markdown), (markdownType, markdown), (fragmentType, markdown)]
        if let trailingBreak = fragment.trailingBreak {
            item.strings.append((trailingBreakType, trailingBreak.written))
        }
        let definitions = fragment.linkDefinitions(in: bytes)
        if !definitions.isEmpty {
            item.strings.append((linkDefinitionsType, definitions))
        }
        if fragment.edges != CopyEdges(), let edges = try? JSONEncoder().encode(fragment.edges) {
            item.data.append((edgesType, edges))
        }
        if bytes.count <= richTextLimit {
            item.lazy = RichTextCopy(fragment: fragment, theme: theme)
        }
        pasteboard.write(item)
    }

    /// Text copied from a code block, which is its own literal text, and nothing richer.
    package static func write(plainText text: String, to pasteboard: any EditorPasteboard) {
        pasteboard.write(PasteboardItem(strings: [(plainTextType, text)]))
    }
}

/// Reads a paste: Markneat's own copies as the Markdown they carry, other apps' HTML as what it formats
/// (`HTMLImporter`), and plain text as Markdown.
package enum PasteboardReader {
    package static let readableTypes = [PasteboardWriter.fragmentType, PasteboardWriter.htmlType, PasteboardWriter.plainTextType]

    package static func canRead(_ pasteboard: any EditorPasteboard) -> Bool {
        pasteboard.holds(anyOf: readableTypes)
    }

    package static func fragment(from pasteboard: any EditorPasteboard) -> DocumentFragment? {
        if let markdown = pasteboard.string(ofType: PasteboardWriter.fragmentType) {
            let trailingBreak = pasteboard.string(ofType: PasteboardWriter.trailingBreakType).flatMap(HardBreakStyle.init(written:))
            let definitions = pasteboard.string(ofType: PasteboardWriter.linkDefinitionsType) ?? ""
            return DocumentFragment(markdown: markdown, trailingBreak: trailingBreak, definitions: definitions, edges: edges(from: pasteboard))
        }
        if let html = pasteboard.string(ofType: PasteboardWriter.htmlType), let fragment = HTMLImporter.fragment(from: html) {
            return fragment
        }
        guard let text = plainText(from: pasteboard), !text.isEmpty else {
            return nil
        }
        return DocumentFragment(markdown: text)
    }

    /// The pasteboard's text, with the blanks a copy of Markneat's own started and ended with, which its Markdown dropped.
    package static func plainText(from pasteboard: any EditorPasteboard) -> String? {
        let edges = edges(from: pasteboard)
        return pasteboard.string(ofType: PasteboardWriter.plainTextType).map(edges.surrounding)
    }

    private static func edges(from pasteboard: any EditorPasteboard) -> CopyEdges {
        pasteboard.data(ofType: PasteboardWriter.edgesType).flatMap { try? JSONDecoder().decode(CopyEdges.self, from: $0) } ?? CopyEdges()
    }
}

/// A copy's HTML and rich text, made when an app pastes it. Its fragment is a snapshot, so edits since the copy don't
/// change what pastes; the notes its markers name but it doesn't hold are read only now (`footnoteSources()`).
nonisolated package struct RichTextCopy: Sendable {
    package static let types = [PasteboardWriter.htmlType, PasteboardWriter.rtfType]

    let fragment: DocumentFragment
    let theme: EditorTheme

    package var html: String {
        HTMLRenderer.page(of: fragment.document, footnotes: fragment.footnoteSources())
    }

    package var rtf: Data? {
        RichTextRenderer.rtf(of: fragment.document, footnotes: fragment.footnoteSources(), theme: theme)
    }
}
