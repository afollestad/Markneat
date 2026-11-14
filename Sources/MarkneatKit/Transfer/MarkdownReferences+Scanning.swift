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

    /// Each `<img src>` and `<a href>` with a value.
    ///
    /// Every `<img …>` or `<a …>`-shaped run, wherever it is: not `HTMLTokenizer`, which skips past what a browser
    /// wouldn't show (a comment, `<style>`, `<script>`), so a `<style>` merely mentioned in a code span would hide every
    /// tag after it. One that's only a look-alike, inside a comment or code, the re-parse check turns away.
    static func htmlDestinations(in text: String) -> [Candidate] {
        var found: [Candidate] = []
        var searchStart = text.startIndex
        while let open = text[searchStart...].firstIndex(of: "<") {
            searchStart = text.index(after: open)
            guard let end = tagEnd(in: text, after: open),
                  let tag = HTMLTag(String(text[open...end])), !tag.isClosing, let attribute = linkAttribute(of: tag),
                  let value = tag.value(of: attribute), !value.isEmpty else {
                continue
            }
            found.append(Candidate(range: open..<text.index(after: end), destination: value, syntax: .html(tag, attribute: attribute)))
            searchStart = text.index(after: end)
        }
        return found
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
