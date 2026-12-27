import Foundation

/// Finding destinations in Markdown source by syntax (`MarkdownReferences.candidates(in:)`): each scan reads only its
/// own form, and may find look-alikes in code or raw text, which a rewrite's re-parse check turns away. By scalar, as
/// Markdown is read: a joiner or mark after a `)` (Persian's U+200C) is one `Character` with it.
extension MarkdownReferences {
    /// Each `](` followed by a destination: an inline link's or image's.
    static func inlineDestinations(in text: String) -> [Candidate] {
        var found: [Candidate] = []
        var searchStart = text.startIndex
        while let marker = text.range(of: "](", options: .literal, range: searchStart..<text.endIndex) {
            searchStart = marker.upperBound
            if let candidate = destination(in: text, from: marker.upperBound) {
                found.append(candidate)
            }
        }
        return found
    }

    /// Each line opening, past any quote markers, list markers, and indentation, with `[label]:` and a destination.
    static func definitionDestinations(in text: String) -> [Candidate] {
        let scalars = text.unicodeScalars
        var found: [Candidate] = []
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = scalars[lineStart...].firstIndex { $0.isNewline } ?? text.endIndex
            if let candidate = definition(in: text, line: lineStart..<lineEnd) {
                found.append(candidate)
            }
            lineStart = lineEnd < text.endIndex ? scalars.index(after: lineEnd) : text.endIndex
        }
        return found
    }

    static func definition(in text: String, line: Range<String.Index>) -> Candidate? {
        let scalars = text.unicodeScalars
        // A footnote's `[^label]:` is text, whose own links the inline scan finds.
        guard let open = labelStart(in: text, line: line), scalars.index(after: open) < line.upperBound,
              scalars[scalars.index(after: open)] != "^" else {
            return nil
        }
        // The label: up to the first unescaped `]`, which must be followed by `:`.
        var position = scalars.index(after: open)
        while position < line.upperBound {
            let character = scalars[position]
            if character == "]" {
                break
            }
            if character == "[" {
                return nil
            }
            position = scalars.index(after: position)
            if character == "\\", position < line.upperBound {
                position = scalars.index(after: position)
            }
        }
        guard position < line.upperBound, scalars.index(after: open) != position else {
            return nil
        }
        let colon = scalars.index(after: position)
        guard colon < line.upperBound, scalars[colon] == ":" else {
            return nil
        }
        return destination(in: text, from: scalars.index(after: colon))
    }

    /// The `[` opening a line, past its indentation and any container markers: `>`, `-`/`+`/`*`, and `1.`/`1)`.
    static func labelStart(in text: String, line: Range<String.Index>) -> String.Index? {
        let scalars = text.unicodeScalars
        var index = line.lowerBound
        while index < line.upperBound {
            let character = scalars[index]
            let next = scalars.index(after: index)
            if character == " " || character == "\t" || character == ">" {
                index = next
            } else if "-+*".unicodeScalars.contains(character), next < line.upperBound, scalars[next] == " " {
                index = next
            } else if ("0"..."9").contains(character) {
                let digitsEnd = scalars[index..<line.upperBound].firstIndex { !("0"..."9").contains($0) } ?? line.upperBound
                guard digitsEnd < line.upperBound, scalars[digitsEnd] == "." || scalars[digitsEnd] == ")" else {
                    return nil
                }
                index = scalars.index(after: digitsEnd)
            } else {
                return character == "[" ? index : nil
            }
        }
        return nil
    }

    /// The destination starting at `start`, after spaces and tabs and at most one line break (as CommonMark allows,
    /// with the next line's indentation and quote markers): `<…>` or a run of non-space characters with balanced
    /// parentheses, on one line.
    static func destination(in text: String, from start: String.Index) -> Candidate? {
        let scalars = text.unicodeScalars
        var first = start
        func skip(_ characters: Set<Unicode.Scalar>) {
            while first < text.endIndex, characters.contains(scalars[first]) {
                first = scalars.index(after: first)
            }
        }
        skip([" ", "\t"])
        if first < text.endIndex, scalars[first].isNewline {
            let isReturn = scalars[first] == "\r"
            first = scalars.index(after: first)
            if isReturn, first < text.endIndex, scalars[first] == "\n" {
                first = scalars.index(after: first)
            }
            skip([" ", "\t", ">"])
        }
        guard first < text.endIndex, !scalars[first].isNewline else {
            return nil
        }
        let end = scalars[first...].firstIndex(where: \.isNewline) ?? text.endIndex
        return scalars[first] == "<" ? angledDestination(in: text, from: first, within: end) : bareDestination(in: text, from: first, within: end)
    }

    /// `<…>`, with no line break or unescaped `<` inside.
    static func angledDestination(in text: String, from first: String.Index, within end: String.Index) -> Candidate? {
        let scalars = text.unicodeScalars
        var index = scalars.index(after: first)
        while index < end {
            let character = scalars[index]
            if character == ">" {
                let raw = text[scalars.index(after: first)..<index]
                return Candidate(range: first..<scalars.index(after: index), destination: decoded(raw), syntax: .markdown(angled: true))
            }
            if character == "<" || character.isNewline {
                return nil
            }
            index = scalars.index(after: index)
            if character == "\\", index < end {
                index = scalars.index(after: index)
            }
        }
        return nil
    }

    /// A run up to an ASCII space or control character, as cmark reads one (other whitespace belongs to it), or a `)`
    /// that closes no `(` in it.
    static func bareDestination(in text: String, from first: String.Index, within end: String.Index) -> Candidate? {
        let scalars = text.unicodeScalars
        var index = first
        var depth = 0
        while index < end {
            let character = scalars[index]
            if character.value <= 0x20 || character.value == 0x7F {
                break
            }
            let next = scalars.index(after: index)
            if character == "\\", next < end, scalars[next].isASCIIPunctuation {
                index = scalars.index(after: next)
                continue
            }
            if character == ")" {
                if depth == 0 {
                    break
                }
                depth -= 1
            } else if character == "(" {
                depth += 1
            }
            index = next
        }
        guard index > first, depth == 0 else {
            return nil
        }
        return Candidate(range: first..<index, destination: decoded(text[first..<index]), syntax: .markdown(angled: false))
    }

    /// Each file an HTML tag names (`MarkdownReferences.tagDestinations(of:)`), covering just its value as written.
    ///
    /// Every tag-shaped run, wherever it is: not `HTMLTokenizer`, which skips past what a browser wouldn't show (a
    /// comment, `<style>`, `<script>`), so a `<style>` merely mentioned in a code span would hide every tag after it. One
    /// that's only a look-alike, inside a comment or code, the re-parse check turns away.
    static func htmlDestinations(in text: String) -> [Candidate] {
        let scalars = text.unicodeScalars
        var found: [Candidate] = []
        var searchStart = text.startIndex
        while let open = scalars[searchStart...].firstIndex(of: "<") {
            searchStart = scalars.index(after: open)
            guard let end = tagEnd(in: text, after: open), let tag = HTMLTag(String(scalars[open...end])), !tag.isClosing else {
                continue
            }
            searchStart = scalars.index(after: end)
            let links = linkAttributes(of: tag)
            guard !links.isEmpty else {
                continue
            }
            var seen: Set<String> = []
            // The first of each attribute, as a browser reads it.
            for value in attributeValues(in: text[open...end]) where seen.insert(value.name.lowercased()).inserted {
                let name = value.name.lowercased()
                guard links.contains(name) else {
                    continue
                }
                let ranges = name == "srcset" ? srcsetURLs(in: text, value.range) : [value.range]
                for range in ranges where !range.isEmpty {
                    found.append(Candidate(range: range, destination: HTMLEntities.decode(text[range]), syntax: .html(quote: value.quote)))
                }
            }
        }
        return found
    }

    /// An attribute's value where it's written in a tag.
    struct AttributeValue {
        let name: Substring
        /// Inside any quotes.
        let range: Range<String.Index>
        let quote: Character?
    }

    /// Each attribute of the tag `tag` that has a value.
    static func attributeValues(in tag: Substring) -> [AttributeValue] {
        let scalars = tag.unicodeScalars
        var values: [AttributeValue] = []
        var index = scalars.index(after: tag.startIndex)
        func skip(while predicate: (Unicode.Scalar) -> Bool) {
            while index < tag.endIndex, predicate(scalars[index]) {
                index = scalars.index(after: index)
            }
        }
        // The tag's name, then its attributes in turn.
        skip { !$0.properties.isWhitespace && $0 != ">" && $0 != "/" }
        while index < tag.endIndex {
            skip { $0.properties.isWhitespace || $0 == "/" }
            let nameStart = index
            skip { !$0.properties.isWhitespace && $0 != "=" && $0 != ">" && $0 != "/" }
            guard index > nameStart else {
                break
            }
            let name = tag[nameStart..<index]
            skip { $0.properties.isWhitespace }
            guard index < tag.endIndex, scalars[index] == "=" else {
                continue
            }
            index = scalars.index(after: index)
            skip { $0.properties.isWhitespace }
            guard index < tag.endIndex else {
                break
            }
            if scalars[index] == "\"" || scalars[index] == "'" {
                let quote = scalars[index]
                let start = scalars.index(after: index)
                guard let end = scalars[start...].firstIndex(of: quote) else {
                    break
                }
                values.append(AttributeValue(name: name, range: start..<end, quote: Character(quote)))
                index = scalars.index(after: end)
            } else {
                let start = index
                skip { !$0.properties.isWhitespace && $0 != ">" }
                values.append(AttributeValue(name: name, range: start..<index, quote: nil))
            }
        }
        return values
    }

    /// Where each URL in the `srcset` written at `value` in `text` is, as a browser splits one: runs of non-space
    /// characters, apart from the commas between them and each one's descriptors (`2x`, `640w`).
    static func srcsetURLs(in text: String, _ value: Range<String.Index>) -> [Range<String.Index>] {
        let scalars = text.unicodeScalars
        var urls: [Range<String.Index>] = []
        var index = value.lowerBound
        func skip(while predicate: (Unicode.Scalar) -> Bool) {
            while index < value.upperBound, predicate(scalars[index]) {
                index = scalars.index(after: index)
            }
        }
        while index < value.upperBound {
            skip { $0.properties.isWhitespace || $0 == "," }
            guard index < value.upperBound else {
                break
            }
            let start = index
            skip { !$0.properties.isWhitespace }
            var end = index
            // Commas ending a URL separate it from the next, with no descriptors between.
            if scalars[scalars.index(before: end)] == "," {
                while end > start, scalars[scalars.index(before: end)] == "," {
                    end = scalars.index(before: end)
                }
                urls.append(start..<end)
                continue
            }
            urls.append(start..<end)
            // Its descriptors, up to a comma outside parentheses.
            var depth = 0
            while index < value.upperBound {
                let character = scalars[index]
                if character == ",", depth == 0 {
                    break
                }
                if character == "(" {
                    depth += 1
                } else if character == ")" {
                    depth = max(depth - 1, 0)
                }
                index = scalars.index(after: index)
            }
        }
        return urls
    }

    /// The `>` closing a tag that opens at `open`, past any quoted attribute value; `nil` if another `<` comes first.
    private static func tagEnd(in text: String, after open: String.Index) -> String.Index? {
        let scalars = text.unicodeScalars
        var quote: Unicode.Scalar?
        var position = scalars.index(after: open)
        while position < text.endIndex {
            let character = scalars[position]
            if let current = quote {
                if character == current {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                return position
            } else if character == "<" {
                return nil
            }
            position = scalars.index(after: position)
        }
        return nil
    }

    /// A Markdown destination as read: backslash escapes and character references decoded.
    static func decoded(_ raw: Substring) -> String {
        HTMLEntities.decode(Substring(unescaped(raw)))
    }

    static func unescaped(_ raw: some StringProtocol) -> String {
        let scalars = raw.unicodeScalars
        var unescaped = String.UnicodeScalarView()
        var index = raw.startIndex
        while index < raw.endIndex {
            let character = scalars[index]
            let next = scalars.index(after: index)
            if character == "\\", next < raw.endIndex, scalars[next].isASCIIPunctuation {
                unescaped.append(scalars[next])
                index = scalars.index(after: next)
            } else {
                unescaped.append(character)
                index = next
            }
        }
        return String(unescaped)
    }
}

extension Unicode.Scalar {
    var isASCIIPunctuation: Bool {
        [0x21...0x2F, 0x3A...0x40, 0x5B...0x60, 0x7B...0x7E].contains { $0.contains(value) }
    }

    /// As `Character.isNewline`.
    var isNewline: Bool {
        Character(self).isNewline
    }
}
