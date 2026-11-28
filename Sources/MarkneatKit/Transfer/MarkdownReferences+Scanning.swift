import Foundation

/// Finding destinations in Markdown source by syntax (`MarkdownReferences.candidates(in:)`): each scan reads only its
/// own form, and may find look-alikes in code or raw text, which a rewrite's re-parse check turns away.
extension MarkdownReferences {
    /// Each `](` followed by a destination: an inline link's or image's.
    static func inlineDestinations(in text: String) -> [Candidate] {
        var found: [Candidate] = []
        var searchStart = text.startIndex
        while let marker = text.range(of: "](", range: searchStart..<text.endIndex) {
            searchStart = marker.upperBound
            if let candidate = destination(in: text, from: marker.upperBound) {
                found.append(candidate)
            }
        }
        return found
    }

    /// The destination of each `![…](…)` in `text`, as read: the `](` closing the first `[` after the `!`, counting the
    /// brackets between.
    static func imageDestinations(in text: String) -> [String] {
        var found: [String] = []
        var searchStart = text.startIndex
        while let marker = text.range(of: "![", range: searchStart..<text.endIndex) {
            searchStart = marker.upperBound
            var depth = 1
            var index = marker.upperBound
            // Its brackets read on only to the next `![`, so a line of them isn't read again for each.
            while index < text.endIndex, depth > 0, !text[index].isNewline, !text[index...].hasPrefix("![") {
                if text[index] == "[" {
                    depth += 1
                } else if text[index] == "]" {
                    depth -= 1
                }
                index = text.index(after: index)
            }
            guard depth == 0, index < text.endIndex, text[index] == "(", let candidate = destination(in: text, from: text.index(after: index)) else {
                continue
            }
            found.append(candidate.destination)
        }
        return found
    }

    /// Each line opening, past any quote markers, list markers, and indentation, with `[label]:` and a destination.
    static func definitionDestinations(in text: String) -> [Candidate] {
        var found: [Candidate] = []
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex { $0.isNewline } ?? text.endIndex
            if let candidate = definition(in: text, line: lineStart..<lineEnd) {
                found.append(candidate)
            }
            lineStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        }
        return found
    }

    static func definition(in text: String, line: Range<String.Index>) -> Candidate? {
        // A footnote's `[^label]:` is text, whose own links the inline scan finds.
        guard let open = labelStart(in: text, line: line), text.index(after: open) < line.upperBound, text[text.index(after: open)] != "^" else {
            return nil
        }
        // The label: up to the first unescaped `]`, which must be followed by `:`.
        var position = text.index(after: open)
        while position < line.upperBound {
            let character = text[position]
            if character == "]" {
                break
            }
            if character == "[" {
                return nil
            }
            position = text.index(after: position)
            if character == "\\", position < line.upperBound {
                position = text.index(after: position)
            }
        }
        guard position < line.upperBound, text.index(after: open) != position else {
            return nil
        }
        let colon = text.index(after: position)
        guard colon < line.upperBound, text[colon] == ":" else {
            return nil
        }
        return destination(in: text, from: text.index(after: colon))
    }

    /// The `[` opening a line, past its indentation and any container markers: `>`, `-`/`+`/`*`, and `1.`/`1)`.
    static func labelStart(in text: String, line: Range<String.Index>) -> String.Index? {
        var index = line.lowerBound
        while index < line.upperBound {
            let character = text[index]
            let next = text.index(after: index)
            if character == " " || character == "\t" || character == ">" {
                index = next
            } else if "-+*".contains(character), next < line.upperBound, text[next] == " " {
                index = next
            } else if character.isASCII, character.isNumber {
                let digitsEnd = text[index..<line.upperBound].firstIndex { !($0.isASCII && $0.isNumber) } ?? line.upperBound
                guard digitsEnd < line.upperBound, text[digitsEnd] == "." || text[digitsEnd] == ")" else {
                    return nil
                }
                index = text.index(after: digitsEnd)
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
        var first = start
        func skip(_ characters: Set<Character>) {
            while first < text.endIndex, characters.contains(text[first]) {
                first = text.index(after: first)
            }
        }
        skip([" ", "\t"])
        if first < text.endIndex, text[first].isNewline {
            first = text.index(after: first)
            skip([" ", "\t", ">"])
        }
        guard first < text.endIndex, !text[first].isNewline else {
            return nil
        }
        let end = text[first...].firstIndex(where: \.isNewline) ?? text.endIndex
        return text[first] == "<" ? angledDestination(in: text, from: first, within: end) : bareDestination(in: text, from: first, within: end)
    }

    /// `<…>`, with no line break or unescaped `<` inside.
    static func angledDestination(in text: String, from first: String.Index, within end: String.Index) -> Candidate? {
        var index = text.index(after: first)
        while index < end {
            let character = text[index]
            if character == ">" {
                let raw = text[text.index(after: first)..<index]
                return Candidate(range: first..<text.index(after: index), destination: decoded(raw), syntax: .markdown(angled: true))
            }
            if character == "<" || character.isNewline {
                return nil
            }
            index = text.index(after: index)
            if character == "\\", index < end {
                index = text.index(after: index)
            }
        }
        return nil
    }

    /// A run up to an ASCII space or control character, as cmark reads one (other whitespace belongs to it), or a `)`
    /// that closes no `(` in it.
    static func bareDestination(in text: String, from first: String.Index, within end: String.Index) -> Candidate? {
        var index = first
        var depth = 0
        while index < end {
            let character = text[index]
            if character.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) {
                break
            }
            let next = text.index(after: index)
            if character == "\\", next < end, text[next].isASCIIPunctuation {
                index = text.index(after: next)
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
        var found: [Candidate] = []
        var searchStart = text.startIndex
        while let open = text[searchStart...].firstIndex(of: "<") {
            searchStart = text.index(after: open)
            guard let end = tagEnd(in: text, after: open), let tag = HTMLTag(String(text[open...end])), !tag.isClosing else {
                continue
            }
            searchStart = text.index(after: end)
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
        var values: [AttributeValue] = []
        var index = tag.index(after: tag.startIndex)
        func skip(while predicate: (Character) -> Bool) {
            while index < tag.endIndex, predicate(tag[index]) {
                index = tag.index(after: index)
            }
        }
        // The tag's name, then its attributes in turn.
        skip { !$0.isWhitespace && $0 != ">" && $0 != "/" }
        while index < tag.endIndex {
            skip { $0.isWhitespace || $0 == "/" }
            let nameStart = index
            skip { !$0.isWhitespace && $0 != "=" && $0 != ">" && $0 != "/" }
            guard index > nameStart else {
                break
            }
            let name = tag[nameStart..<index]
            skip { $0.isWhitespace }
            guard index < tag.endIndex, tag[index] == "=" else {
                continue
            }
            index = tag.index(after: index)
            skip { $0.isWhitespace }
            guard index < tag.endIndex else {
                break
            }
            if tag[index] == "\"" || tag[index] == "'" {
                let quote = tag[index]
                let start = tag.index(after: index)
                guard let end = tag[start...].firstIndex(of: quote) else {
                    break
                }
                values.append(AttributeValue(name: name, range: start..<end, quote: quote))
                index = tag.index(after: end)
            } else {
                let start = index
                skip { !$0.isWhitespace && $0 != ">" }
                values.append(AttributeValue(name: name, range: start..<index, quote: nil))
            }
        }
        return values
    }

    /// Where each URL in the `srcset` written at `value` in `text` is, as a browser splits one: runs of non-space
    /// characters, apart from the commas between them and each one's descriptors (`2x`, `640w`).
    static func srcsetURLs(in text: String, _ value: Range<String.Index>) -> [Range<String.Index>] {
        var urls: [Range<String.Index>] = []
        var index = value.lowerBound
        func skip(while predicate: (Character) -> Bool) {
            while index < value.upperBound, predicate(text[index]) {
                index = text.index(after: index)
            }
        }
        while index < value.upperBound {
            skip { $0.isWhitespace || $0 == "," }
            guard index < value.upperBound else {
                break
            }
            let start = index
            skip { !$0.isWhitespace }
            var end = index
            // Commas ending a URL separate it from the next, with no descriptors between.
            if text[text.index(before: end)] == "," {
                while end > start, text[text.index(before: end)] == "," {
                    end = text.index(before: end)
                }
                urls.append(start..<end)
                continue
            }
            urls.append(start..<end)
            // Its descriptors, up to a comma outside parentheses.
            var depth = 0
            while index < value.upperBound {
                let character = text[index]
                if character == ",", depth == 0 {
                    break
                }
                if character == "(" {
                    depth += 1
                } else if character == ")" {
                    depth = max(depth - 1, 0)
                }
                index = text.index(after: index)
            }
        }
        return urls
    }

    /// The `>` closing a tag that opens at `open`, past any quoted attribute value; `nil` if another `<` comes first.
    private static func tagEnd(in text: String, after open: String.Index) -> String.Index? {
        var quote: Character?
        var position = text.index(after: open)
        while position < text.endIndex {
            let character = text[position]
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
            position = text.index(after: position)
        }
        return nil
    }

    /// A Markdown destination as read: backslash escapes and character references decoded.
    static func decoded(_ raw: Substring) -> String {
        var unescaped = ""
        var index = raw.startIndex
        while index < raw.endIndex {
            let character = raw[index]
            let next = raw.index(after: index)
            if character == "\\", next < raw.endIndex, raw[next].isASCIIPunctuation {
                unescaped.append(raw[next])
                index = raw.index(after: next)
            } else {
                unescaped.append(character)
                index = next
            }
        }
        return HTMLEntities.decode(Substring(unescaped))
    }
}

private extension Character {
    var isASCIIPunctuation: Bool {
        isASCII && (isPunctuation || isSymbol)
    }
}
