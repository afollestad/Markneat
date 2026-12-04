import Foundation

/// Names a file ⌘N created after what it says, until the person renames it themselves.
///
/// The name comes from the document's first block when that's a heading or paragraph (in any list or quote), with its
/// Markdown stripped: `# Trip Plans` names the file `Trip Plans.md`. A document that starts with anything else, or
/// with nothing, is "Untitled". Only the first block counts, so adding a heading further down never renames the file.
public enum AutoNamer {
    /// The longest name, in characters, a title produces.
    public static let maximumLength = 80
    /// Room for a ` 99` suffix and an extension inside the file system's 255-byte name limit.
    static let maximumBytes = 240

    /// The file name stem `document` suggests.
    public static func stem(for document: MarkdownDocument) -> String {
        sanitizedStem(title(of: document) ?? "")
    }

    /// Where `url` should move so its name matches `document`, or `nil` when its name already does.
    ///
    /// A numbered name stays while the plain one belongs to another file: `Trip 2.md` titled "Trip" keeps its name
    /// beside `Trip.md`, and takes the plain one once that's free.
    public static func proposedURL(for url: URL, document: MarkdownDocument) -> URL? {
        let stem = stem(for: document)
        let current = url.deletingPathExtension().lastPathComponent
        let directory = url.deletingLastPathComponent()
        if current == stem {
            return nil
        }
        let plain = directory.appendingPathComponent(url.pathExtension.isEmpty ? stem : "\(stem).\(url.pathExtension)")
        if FileNames.isVariant(current, of: stem), FileNames.isTaken(plain, excluding: url) {
            return nil
        }
        let proposed = FileNames.unique(stem: stem, pathExtension: url.pathExtension, in: directory, excluding: url)
        return proposed.lastPathComponent == url.lastPathComponent ? nil : proposed
    }

    /// The first line of the first block's text, when that block is a paragraph or heading.
    static func title(of document: MarkdownDocument) -> String? {
        for index in document.leaves.indices {
            switch document.leaves[index].kind {
            case .frontMatter, .empty, .thematicBreak, .raw(.referenceDefinition), .raw(.footnoteDefinition):
                continue
            case .paragraph, .heading:
                return firstLine(of: document.content(at: index))
            default:
                return nil
            }
        }
        return nil
    }

    /// The text before the first line break, soft or hard. A soft break displays as a space, so only its span tells
    /// where the source's first line ends.
    private static func firstLine(of content: LeafContent) -> String {
        guard case .inline(let inline) = content else {
            return PlainTextProjection.text(of: content)
        }
        let end = inline.spans.compactMap { span -> Int? in
            switch span.style {
            case .softBreak, .hardBreak:
                span.range.lowerBound
            default:
                nil
            }
        }.min() ?? inline.length
        let utf16 = inline.text.utf16
        return String(utf16[utf16.startIndex..<utf16.index(utf16.startIndex, offsetBy: end)]) ?? ""
    }

    /// `title` made into a file name: no `/` or `:`, whitespace collapsed, no leading `.`, and capped in length.
    static func sanitizedStem(_ title: String) -> String {
        // U+FFFC stands in for an inline image or a footnote's marker.
        let cleaned = String(title.unicodeScalars.filter { $0 != "/" && $0 != ":" && $0 != "\u{FFFC}" }.map { scalar -> Character in
            // Only `Cc`: `CharacterSet.controlCharacters` also holds format characters, such as the joiner inside 🧑‍🚀.
            scalar.properties.generalCategory == .control || scalar.properties.isWhitespace ? " " : Character(scalar)
        })
        var stem = cleaned.split(separator: " ").joined(separator: " ")
        while stem.hasPrefix(".") {
            stem = String(stem.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if stem.count > maximumLength {
            stem = String(stem.prefix(maximumLength))
        }
        while stem.utf8.count > maximumBytes {
            stem.removeLast()
        }
        stem = stem.trimmingCharacters(in: .whitespaces)
        return stem.isEmpty ? FileOperations.untitledName : stem
    }
}
