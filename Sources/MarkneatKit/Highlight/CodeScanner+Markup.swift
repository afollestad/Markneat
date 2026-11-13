import Foundation

/// HTML and XML, which read differently inside a tag than between tags: quotes and attribute names mean something only
/// inside one, so an apostrophe in text (`Don't`) never opens a string.
extension CodeScanner {
    mutating func runMarkup() {
        var isInsideTag = false
        while index < length {
            isInsideTag = isInsideTag ? scanInsideTag() : scanMarkupText()
        }
    }

    /// Text between tags, where only a tag, comment, declaration, or entity starts; returns whether a tag opened.
    private mutating func scanMarkupText() -> Bool {
        switch units[index] {
        case ASCII.lessThan:
            return scanTagOpening()
        case ASCII.ampersand:
            scanEntity()
        default:
            index += 1
        }
        return false
    }

    /// `<!-- … -->`, `<!DOCTYPE …>`, `<?xml …?>`, or a tag's `<name` or `</name`; returns whether a tag opened.
    private mutating func scanTagOpening() -> Bool {
        if matches(ASCII.markupCommentOpen, at: index) {
            let close = find(ASCII.markupCommentClose, from: index + ASCII.markupCommentOpen.count)
            emit(.comment, from: index, to: close.map { $0 + ASCII.markupCommentClose.count } ?? length)
            return false
        }
        let next = index + 1
        guard next < length else {
            index += 1
            return false
        }
        if units[next] == ASCII.bang || units[next] == ASCII.question {
            emit(.tag, from: index, to: firstOnLine(ASCII.greaterThan, from: next).map { $0 + 1 } ?? lineEnd(from: next))
            return false
        }
        let nameStart = units[next] == ASCII.slash ? next + 1 : next
        guard nameStart < length, isMarkupNameStart(units[nameStart]) else {
            index += 1
            return false
        }
        emit(.tag, from: index, to: markupNameEnd(from: nameStart + 1))
        return true
    }

    /// Inside a tag: attribute names, quoted values, and the `>` that closes it; returns whether the tag is still open.
    private mutating func scanInsideTag() -> Bool {
        let unit = units[index]
        switch unit {
        case ASCII.greaterThan:
            index += 1
            return false
        case ASCII.lessThan:
            // A tag left unclosed; the text scan reads the new one.
            return false
        case ASCII.quote, ASCII.apostrophe:
            let rule = unit == ASCII.quote ? ASCII.markupDoubleQuoted : ASCII.markupSingleQuoted
            emit(.string, from: index, to: stringEnd(rule, from: index + 1))
        default:
            if isMarkupNameStart(unit) {
                emit(.key, from: index, to: markupNameEnd(from: index + 1))
            } else {
                index += 1
            }
        }
        return true
    }

    /// `&amp;`, `&#169;`, or `&#x1F600;`; an `&` without its `;` is text.
    private mutating func scanEntity() {
        var nameStart = index + 1
        if nameStart < length, units[nameStart] == ASCII.hash {
            nameStart += 1
        }
        let nameEnd = alphanumericEnd(from: nameStart)
        guard nameEnd > nameStart, nameEnd < length, units[nameEnd] == ASCII.semicolon else {
            index += 1
            return
        }
        emit(.tag, from: index, to: nameEnd + 1)
    }

    private func isMarkupNameStart(_ unit: UInt16) -> Bool {
        ASCII.isLetter(unit) || unit == ASCII.underscore || unit == ASCII.colon || unit >= 0x80
    }

    /// Past a tag or attribute name's letters, digits, and `_`, `:`, `.`, `-` (`xml:lang`, `data-id`).
    private func markupNameEnd(from start: Int) -> Int {
        var position = start
        while position < length {
            let unit = units[position]
            guard isMarkupNameStart(unit) || ASCII.isDigit(unit) || unit == ASCII.dot || unit == ASCII.minus else {
                break
            }
            position += 1
        }
        return position
    }
}

extension ASCII {
    static let markupCommentOpen = Array("<!--".utf16)
    static let markupCommentClose = Array("-->".utf16)
    /// Attribute values have no escapes; an unterminated one ends with its line, as other single-line strings do.
    static let markupDoubleQuoted = StringRule("\"", escapes: false)
    static let markupSingleQuoted = StringRule("'", escapes: false)
}
