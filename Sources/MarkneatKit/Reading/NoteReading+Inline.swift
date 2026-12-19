import Foundation

/// A block's inline content as attributed text, its spans swept in order so nested and overlapping styles combine.
struct InlineReader {
    enum Piece {
        case text(AttributedString)
        case image(ReadingImage)
    }

    let footnotes: FootnoteNotes

    /// The text, each image as its alt text.
    func text(of content: InlineContent) -> AttributedString {
        pieces(of: content, splittingImages: false).reduce(into: AttributedString()) { text, piece in
            if case .text(let more) = piece {
                text += more
            }
        }
    }

    /// The text between images, and the images. Text loses the space beside an image, which on a line of its own would
    /// indent it, and is left out where that's all it holds.
    func pieces(of content: InlineContent) -> [Piece] {
        let pieces = pieces(of: content, splittingImages: true)
        return pieces.indices.compactMap { index in
            guard case .text(var text) = pieces[index] else {
                return pieces[index]
            }
            if index > 0 {
                text = Self.trimmed(text, fromStart: true)
            }
            if index < pieces.count - 1 {
                text = Self.trimmed(text, fromStart: false)
            }
            return text.characters.isEmpty ? nil : .text(text)
        }
    }

    private static func trimmed(_ text: AttributedString, fromStart: Bool) -> AttributedString {
        let characters = text.characters
        if fromStart {
            let start = characters.firstIndex { !$0.isWhitespace } ?? characters.endIndex
            return AttributedString(text[start...])
        }
        guard let last = characters.lastIndex(where: { !$0.isWhitespace }) else {
            return AttributedString()
        }
        return AttributedString(text[...last])
    }

    private func pieces(of content: InlineContent, splittingImages: Bool) -> [Piece] {
        let units = Array(content.text.utf16)
        var bounds: Set<Int> = [0, units.count]
        for span in content.spans {
            bounds.insert(min(max(span.range.lowerBound, 0), units.count))
            bounds.insert(min(max(span.range.upperBound, 0), units.count))
        }
        let edges = bounds.sorted()
        var pieces: [Piece] = []
        var text = AttributedString()
        var next = 0
        var active: [InlineSpan] = []
        for (start, end) in zip(edges, edges.dropFirst()) where start < end {
            active.removeAll { $0.range.upperBound <= start }
            while next < content.spans.count, content.spans[next].range.lowerBound <= start {
                if content.spans[next].range.upperBound > start {
                    active.append(content.spans[next])
                }
                next += 1
            }
            if splittingImages, let image = Self.image(in: active) {
                Self.flush(&text, into: &pieces)
                pieces.append(.image(image))
                continue
            }
            text += segment(String(decoding: units[start..<end], as: UTF16.self), styledBy: active)
        }
        Self.flush(&text, into: &pieces)
        return pieces
    }

    private func segment(_ written: String, styledBy spans: [InlineSpan]) -> AttributedString {
        var attributes = AttributeContainer()
        var intent: InlinePresentationIntent = []
        var shown = written
        for span in spans {
            switch span.style {
            case .strong:
                intent.insert(.stronglyEmphasized)
            case .emphasis:
                intent.insert(.emphasized)
            case .strikethrough:
                intent.insert(.strikethrough)
            case .code:
                intent.insert(.code)
            case .underline:
                attributes[ReadingUnderline.self] = true
            case .link(let link):
                attributes.link = Self.url(link.destination)
            case .image(let image):
                shown = image.alt
            case .hardBreak:
                shown = "\n"
            case .footnoteReference(let label):
                if let number = footnotes.number(of: label) {
                    shown = "\(number)"
                    attributes[ReadingFootnote.self] = number
                } else {
                    shown = "[^\(label)]"
                }
            case .softBreak, .raw:
                break
            }
        }
        if !intent.isEmpty {
            attributes.inlinePresentationIntent = intent
        }
        return AttributedString(shown, attributes: attributes)
    }

    private static func image(in spans: [InlineSpan]) -> ReadingImage? {
        var link: String?
        var found: ImageSpec?
        for span in spans {
            switch span.style {
            case .image(let image):
                found = image
            case .link(let spec):
                link = spec.destination
            default:
                break
            }
        }
        return found.map { ReadingImage(source: $0.source, alt: $0.alt, link: link) }
    }

    private static func flush(_ text: inout AttributedString, into pieces: inout [Piece]) {
        defer { text = AttributedString() }
        guard !String(text.characters).allSatisfy(\.isWhitespace) else {
            return
        }
        pieces.append(.text(text))
    }

    /// `destination` percent-encoded whole, which `NoteReading.destination(of:)` reads back as written: encoding only what
    /// a URL can't hold would leave a `%` a destination already escapes ambiguous.
    static func url(_ destination: String) -> URL? {
        destination.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: $0) }
    }
}
