import Foundation

/// The Markdown for each inline construct.
extension InlineSerializer {
    func opening(_ span: InlineSpan, text: [UInt16]) -> String {
        switch span.style {
        case .strong(let delimiter):
            return safe ? "<strong>" : emphasisDelimiter(delimiter, single: false, around: span.range, text: text, closing: false)
        case .emphasis(let delimiter):
            return safe ? "<em>" : emphasisDelimiter(delimiter, single: true, around: span.range, text: text, closing: false)
        case .strikethrough(let delimiter):
            return safe ? "<del>" : strikeDelimiter(delimiter, closing: false)
        case .underline(let tag):
            return Self.htmlTags(tag).open
        case .link(let link):
            switch linkForm(link, span: span, text: text) {
            case .autolink:
                return "<"
            case .html:
                if let written = link.htmlTag, var tag = HTMLTag(written) {
                    // The tag as written, rewritten only where the link changed.
                    if tag.value(of: "href") != link.destination, tag.value(of: "href") != nil || !link.destination.isEmpty {
                        tag.setAttribute("href", to: Self.attribute(link.destination))
                    }
                    if let title = link.title, tag.value(of: "title") != title {
                        tag.setAttribute("title", to: Self.attribute(title))
                    }
                    return tag.source
                }
                var tag = "<a href=\"\(Self.attribute(link.destination))\""
                if let title = link.title {
                    tag += " title=\"\(Self.attribute(title))\""
                }
                return tag + ">"
            case .inline, .reference:
                return "["
            }
        case .code, .image, .footnoteReference, .softBreak, .hardBreak, .raw:
            return ""
        }
    }

    func closing(_ span: InlineSpan, text: [UInt16]) -> String {
        switch span.style {
        case .strong(let delimiter):
            return safe ? "</strong>" : emphasisDelimiter(delimiter, single: false, around: span.range, text: text, closing: true)
        case .emphasis(let delimiter):
            return safe ? "</em>" : emphasisDelimiter(delimiter, single: true, around: span.range, text: text, closing: true)
        case .strikethrough(let delimiter):
            return safe ? "</del>" : strikeDelimiter(delimiter, closing: true)
        case .underline(let tag):
            return Self.htmlTags(tag).close
        case .link(let link):
            switch linkForm(link, span: span, text: text) {
            case .autolink:
                return ">"
            case .html:
                return "</a>"
            case .reference(let label):
                return "][\(label)]"
            case .inline:
                return "](" + Self.destination(link.destination) + Self.title(link.title) + ")"
            }
        case .code, .image, .footnoteReference, .softBreak, .hardBreak, .raw:
            return ""
        }
    }

    /// A footnote's marker, `[^label]`, its label as written.
    static func footnoteReference(_ label: String) -> String {
        "[^" + label + "]"
    }

    static func image(_ image: ImageSpec, safe: Bool) -> String {
        if let source = image.htmlTag, var tag = HTMLTag(source) {
            // Only a size the tag doesn't already say: setting one writes the tag afresh, its layout lost.
            if let width = image.width, tag.value(of: "width") != String(width) {
                tag.setAttribute("width", to: String(width))
            }
            if let height = image.height, tag.value(of: "height") != String(height) {
                tag.setAttribute("height", to: String(height))
            }
            return tag.source
        }
        if image.width != nil || image.height != nil {
            var tag = "<img src=\"\(attribute(image.source))\" alt=\"\(attribute(image.alt))\""
            if let title = image.title {
                tag += " title=\"\(attribute(title))\""
            }
            if let width = image.width {
                tag += " width=\"\(width)\""
            }
            if let height = image.height {
                tag += " height=\"\(height)\""
            }
            return tag + ">"
        }
        // Its alt sits in brackets, which one of its own would end early (`shot [draft.png`, inserted by name).
        let alt = MarkdownEscaper.escapeInline(Substring(image.alt), before: nil, after: nil, safe: safe, inLinkText: true)
        return "![" + alt + "](" + destination(image.source) + title(image.title) + ")"
    }

    /// The delimiters a new span of `format` is written between (`InlineFormat.style`), as source mode types them; nil for
    /// code, whose backticks depend on its text (`code(_:backticks:)`).
    static func delimiters(of format: InlineFormat) -> (open: String, close: String)? {
        switch format.style {
        case .strong(let delimiter):
            delimiter == .underscore ? ("__", "__") : ("**", "**")
        case .emphasis(let delimiter):
            delimiter == .underscore ? ("_", "_") : ("*", "*")
        case .strikethrough(let delimiter):
            delimiter == .tilde(count: 1) ? ("~", "~") : ("~~", "~~")
        case .underline(let tag):
            htmlTags(tag)
        default:
            nil
        }
    }

    /// A code span: backticks one longer than any run inside, padded when the text starts or ends with a backtick, or
    /// with a space on both ends (which CommonMark would strip). An HTML `<code>` tag's is `htmlCode(_:text:inLinkText:)`.
    static func code(_ text: String, backticks: Int) -> String {
        let longestRun = text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
        let fence = String(repeating: "`", count: max(backticks, longestRun + 1))
        let needsPadding = text.hasPrefix("`") || text.hasSuffix("`")
            || (text.hasPrefix(" ") && text.hasSuffix(" ") && text.contains { $0 != " " })
        let padding = needsPadding ? " " : ""
        return fence + padding + text + padding + fence
    }

    // MARK: Pieces

    private func emphasisDelimiter(_ delimiter: Delimiter, single: Bool, around range: Range<Int>, text: [UInt16], closing: Bool) -> String {
        switch delimiter {
        case .html(let tag):
            return closing ? Self.htmlTags(tag).close : Self.htmlTags(tag).open
        case .underscore where !isIntraword(range, text: text):
            return single ? "_" : "__"
        case .asterisk, .underscore, .tilde:
            // `_` can't open or close emphasis between letters, and `*` can.
            return single ? "*" : "**"
        }
    }

    /// Whether the character at `index` (when there's one) is a letter or digit, beside which `_` can't open or close
    /// emphasis.
    static func isWordCharacter(at index: Int, in text: [UInt16]) -> Bool {
        guard index >= 0, index < text.count, let scalar = Unicode.Scalar(text[index]) else {
            return false
        }
        return CharacterSet.alphanumerics.contains(scalar)
    }

    private func strikeDelimiter(_ delimiter: Delimiter, closing: Bool) -> String {
        switch delimiter {
        case .html(let tag):
            return closing ? Self.htmlTags(tag).close : Self.htmlTags(tag).open
        case .tilde(let count):
            return String(repeating: "~", count: min(max(count, 1), 2))
        case .asterisk, .underscore:
            return "~~"
        }
    }

    private func isIntraword(_ range: Range<Int>, text: [UInt16]) -> Bool {
        Self.isWordCharacter(at: range.lowerBound - 1, in: text) || Self.isWordCharacter(at: range.upperBound, in: text)
    }

    func linkForm(_ link: LinkSpec, span: InlineSpan, text: [UInt16]) -> LinkSpec.Form {
        switch link.form {
        case .autolink:
            // `<…>` only works when the text is the destination itself, and holds no other style: a style over part of
            // the text needs the inline form's brackets to hold it.
            let shown = Self.string(text, span.range)
            let isSelf = shown == link.destination || "mailto:" + shown == link.destination
            // (A span overlapping the link but not holding it whole: one with an edge inside it.)
            let holdsStyle = spans.hasEdge(strictlyInside: span.range)
            return isSelf && !safe && !holdsStyle && !shown.contains(where: { $0 == "<" || $0 == ">" || $0 == " " }) ? .autolink : .inline
        case .reference(let label) where label.isEmpty || safe || references.map({ !$0.resolves(label, as: link) }) == true:
            // Safe mode can't count on the label resolving where the text lands, and a label the document doesn't define
            // (its definition deleted, or renamed, since the link was read) doesn't, nor one it defines otherwise (a link
            // pasted from another document, keeping where it went there).
            return .inline
        case .html where safe:
            return .inline
        default:
            return link.form
        }
    }

    /// A link destination, in angle brackets when it has characters a bare one can't hold.
    static func destination(_ destination: String) -> String {
        var depth = 0
        var isBalanced = true
        for character in destination {
            if character == "(" {
                depth += 1
            } else if character == ")" {
                depth -= 1
                isBalanced = isBalanced && depth >= 0
            }
        }
        let needsBrackets = destination.isEmpty || depth != 0 || !isBalanced
            || destination.contains { $0 == " " || $0 == "<" || $0 == ">" || $0.isNewline || ($0.asciiValue.map { $0 < 32 } ?? false) }
        guard needsBrackets else {
            return destination.replacingOccurrences(of: "\\", with: "\\\\")
        }
        let escaped = destination.reduce(into: "") { result, character in
            if character == "<" || character == ">" || character == "\\" {
                result.append("\\")
            }
            result.append(character.isNewline ? " " : character)
        }
        return "<" + escaped + ">"
    }

    static func title(_ title: String?) -> String {
        guard let title else {
            return ""
        }
        return " \"" + title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `value` escaped for a double-quoted attribute. Line breaks are escaped too: a tag broken across lines may read
    /// as something else (a resized image's, on its own line, as an HTML block that isn't one).
    static func attribute(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\r", with: "&#13;").replacingOccurrences(of: "\n", with: "&#10;")
    }
}
