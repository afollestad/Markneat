import Foundation

/// One HTML tag, parsed loosely enough for the tags Markdown authors write (`<img src="a.png" width=200>`,
/// `<p align="center">`, `</strong>`), and edited without disturbing anything it doesn't change.
public struct HTMLTag: Sendable, Hashable {
    public struct Attribute: Sendable, Hashable {
        public var name: String
        public var value: String?
        /// The quote character the source used (`"` or `'`), or `nil` for an unquoted or valueless attribute.
        public var quote: Character?
    }

    /// The tag name, lowercased.
    public let name: String
    public let isClosing: Bool
    public let isSelfClosing: Bool
    public private(set) var attributes: [Attribute]
    /// The tag as written, updated by `setAttribute(_:to:)`.
    public private(set) var source: String

    /// Parses a single tag such as `<img src="x">` or `</p>`; `nil` for anything else (comments, declarations, text).
    public init?(_ source: String) {
        var scanner = TagScanner(source)
        guard let parsed = scanner.parse() else {
            return nil
        }
        name = parsed.name
        isClosing = parsed.isClosing
        isSelfClosing = parsed.isSelfClosing
        attributes = parsed.attributes
        self.source = source
    }

    /// The attribute's value as a browser reads it: its entities decoded (`Q&amp;A` is `Q&A`), the way a value set
    /// through `setAttribute(_:to:)`, escaped, reads back.
    public func value(of attribute: String) -> String? {
        attributes.first { $0.name.caseInsensitiveCompare(attribute) == .orderedSame }?.value.map { HTMLEntities.decode(Substring($0)) }
    }

    /// Sets an attribute to `value`, written as given (escape it first, as for a double-quoted value), keeping every other
    /// attribute's order, spelling, and quoting. A new attribute goes at the end, double-quoted; in a single-quoted one,
    /// a `'` is escaped too, which would end it there.
    public mutating func setAttribute(_ name: String, to value: String) {
        if let index = attributes.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            let quote = attributes[index].quote ?? "\""
            attributes[index].value = quote == "'" ? value.replacingOccurrences(of: "'", with: "&#39;", options: .literal) : value
            attributes[index].quote = quote
        } else {
            attributes.append(Attribute(name: name, value: value, quote: "\""))
        }
        source = rendered()
    }

    /// The tag written afresh on one line, attributes as they are: a line Markdown starts an HTML block at.
    public var onOneLine: String {
        rendered()
    }

    /// The tag with its last attribute on a line of its own, so the line it starts on holds no whole tag, which
    /// Markdown would start an HTML block at (`MarkdownDocument.resizeImage`); `nil` for a tag with no attributes.
    public var breakingBeforeLastAttribute: String? {
        attributes.isEmpty ? nil : rendered(breakingBeforeLast: true)
    }

    private func rendered(breakingBeforeLast: Bool = false) -> String {
        var result = "<" + (isClosing ? "/" : "") + originalName
        for (number, attribute) in attributes.enumerated() {
            result += (breakingBeforeLast && number == attributes.count - 1 ? "\n" : " ") + attribute.name
            if let value = attribute.value {
                let quote = attribute.quote.map(String.init) ?? ""
                result += "=" + quote + value + quote
            }
        }
        return result + (isSelfClosing ? (source.hasSuffix(" />") ? " />" : "/>") : ">")
    }

    /// The tag name as the source spelled it (`IMG` stays `IMG`).
    private var originalName: String {
        let afterBracket = source.unicodeScalars.dropFirst(isClosing ? 2 : 1)
        return String(afterBracket.prefix { !$0.properties.isWhitespace && $0 != ">" && $0 != "/" })
    }
}

private struct TagScanner {
    private let characters: [Unicode.Scalar]
    private var index = 0

    init(_ source: String) {
        characters = Array(source.unicodeScalars)
    }

    struct Parsed {
        var name: String
        var isClosing: Bool
        var isSelfClosing: Bool
        var attributes: [HTMLTag.Attribute]
    }

    mutating func parse() -> Parsed? {
        guard characters.first == "<", characters.last == ">" else {
            return nil
        }
        index = 1
        let isClosing = consume("/")
        let name = readWhile { $0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "-" }
        guard name.unicodeScalars.first?.properties.isAlphabetic == true else {
            return nil
        }
        var attributes: [HTMLTag.Attribute] = []
        while true {
            skipWhitespace()
            if index >= characters.count - 1 {
                return Parsed(name: name.lowercased(), isClosing: isClosing, isSelfClosing: false, attributes: attributes)
            }
            if characters[index] == "/" {
                guard index == characters.count - 2 else {
                    return nil
                }
                return Parsed(name: name.lowercased(), isClosing: isClosing, isSelfClosing: true, attributes: attributes)
            }
            guard let attribute = readAttribute() else {
                return nil
            }
            attributes.append(attribute)
        }
    }

    private mutating func readAttribute() -> HTMLTag.Attribute? {
        let name = readWhile { !$0.properties.isWhitespace && $0 != "=" && $0 != ">" && $0 != "/" && $0 != "\"" && $0 != "'" }
        guard !name.isEmpty else {
            return nil
        }
        skipWhitespace()
        guard consume("=") else {
            return HTMLTag.Attribute(name: name, value: nil, quote: nil)
        }
        skipWhitespace()
        guard index < characters.count - 1 else {
            return nil
        }
        let quote = characters[index]
        if quote == "\"" || quote == "'" {
            index += 1
            let value = readWhile { $0 != quote }
            guard consume(quote) else {
                return nil
            }
            return HTMLTag.Attribute(name: name, value: value, quote: Character(quote))
        }
        let value = readWhile { !$0.properties.isWhitespace && $0 != ">" }
        return HTMLTag.Attribute(name: name, value: value, quote: nil)
    }

    private mutating func consume(_ character: Unicode.Scalar) -> Bool {
        guard index < characters.count, characters[index] == character else {
            return false
        }
        index += 1
        return true
    }

    private mutating func skipWhitespace() {
        while index < characters.count, characters[index].properties.isWhitespace {
            index += 1
        }
    }

    private mutating func readWhile(_ predicate: (Unicode.Scalar) -> Bool) -> String {
        let start = index
        // The closing `>` is never part of a name or value.
        while index < characters.count - 1, predicate(characters[index]) {
            index += 1
        }
        return String(String.UnicodeScalarView(characters[start..<index]))
    }
}
