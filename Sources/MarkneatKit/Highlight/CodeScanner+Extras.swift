import Foundation

/// The constructs a comment, string, and keyword table can't describe, each read by hand for the languages that have it.
extension CodeScanner {
    /// Scans a language-specific construct starting at `index`; returns whether there was one.
    mutating func scanExtra(_ unit: UInt16) -> Bool {
        let features = spec.features
        switch unit {
        case ASCII.atSign:
            return scanAtName()
        case ASCII.hash:
            return scanHashConstruct()
        case ASCII.dollar where features.has(.bashVariables):
            return scanBashVariable()
        case ASCII.colon where features.has(.rubySymbols):
            return scanRubySymbol()
        case ASCII.leftBracket where features.has(.tableHeaders) && !lineHasContent:
            return scanTableHeader()
        case ASCII.tilde where features.has(.yamlNull):
            return scanYAMLNull()
        case ASCII.slash where features.has(.regexLiterals):
            return scanRegularExpression()
        case ASCII.apostrophe where features.has(.characterLiterals):
            return scanCharacterLiteral()
        case ASCII.leftBrace where features.has(.css):
            ruleDepth += 1
            index += 1
            return true
        case ASCII.rightBrace where features.has(.css):
            ruleDepth = max(0, ruleDepth - 1)
            index += 1
            return true
        default:
            return false
        }
    }

    /// How an identifier reads beyond the keyword table: a key before its separator, or a CSS or SQL function name.
    func identifierKind(from start: Int, to end: Int) -> CodeTokenKind? {
        let features = spec.features
        if features.has(.yamlKeys), isYAMLKey(from: start, to: end) {
            return .key
        }
        if features.has(.bareKeys), let separator = spec.keySeparator, isFollowed(by: separator, at: end) {
            return .key
        }
        if features.has(.css), ruleDepth > 0, isFollowed(by: ASCII.colon, at: end) {
            return .key
        }
        if features.has(.functionCalls), end < length, units[end] == ASCII.leftParen {
            return .keyword
        }
        return spec.keywords.contains(units, from: start, to: end) ? .keyword : nil
    }

    /// A YAML key: a name at a line's start (past indentation and `- ` markers) before a `:` that ends the line or
    /// meets a space, so `http://…` and `a:b` in a value stay text.
    private func isYAMLKey(from start: Int, to end: Int) -> Bool {
        let separator = skipBlanks(from: end)
        guard separator < length, units[separator] == ASCII.colon else {
            return false
        }
        let after = separator + 1
        guard after == length || ASCII.isBlank(units[after]) || ASCII.isLineBreak(units[after]) else {
            return false
        }
        var before = start - 1
        while before >= 0, ASCII.isBlank(units[before]) || units[before] == ASCII.minus {
            before -= 1
        }
        return before < 0 || ASCII.isLineBreak(units[before])
    }

    /// `@MainActor`, `@functools.wraps`, or CSS's `@media`; an `@` inside a word (`a@b`) or before a space is an operator.
    private mutating func scanAtName() -> Bool {
        guard let kind = spec.atKind, index + 1 < length, isIdentifierStart(at: index + 1),
              index == 0 || !isIdentifierPart(units[index - 1]) else {
            return false
        }
        var end = identifierEnd(from: index + 2)
        while end + 1 < length, units[end] == ASCII.dot, ASCII.isLetter(units[end + 1]) || units[end + 1] == ASCII.underscore {
            end = identifierEnd(from: end + 2)
        }
        emit(kind, from: index, to: end)
        return true
    }

    private mutating func scanHashConstruct() -> Bool {
        let features = spec.features
        if features.has(.rustAttributes) {
            return scanRustAttribute()
        }
        if features.has(.preprocessor), !lineHasContent {
            return scanDirective()
        }
        if features.has(.css), ruleDepth > 0 {
            return scanHexColor()
        }
        return false
    }

    /// `#[derive(Debug)]` or `#![allow(…)]` through its matching `]`, or the line's end when that never comes.
    private mutating func scanRustAttribute() -> Bool {
        let open = index + 1 < length && units[index + 1] == ASCII.bang ? index + 2 : index + 1
        guard open < length, units[open] == ASCII.leftBracket else {
            return false
        }
        var depth = 0
        var position = open
        while position < length, !ASCII.isLineBreak(units[position]) {
            let unit = units[position]
            position += 1
            if unit == ASCII.leftBracket {
                depth += 1
            } else if unit == ASCII.rightBracket {
                depth -= 1
                if depth == 0 {
                    break
                }
            }
        }
        emit(.attribute, from: index, to: position)
        return true
    }

    /// `#include`, `# define`: the directive is an attribute, and an include's `<path>` a string, as a quoted one is.
    private mutating func scanDirective() -> Bool {
        let nameStart = skipBlanks(from: index + 1)
        guard nameStart < length, ASCII.isLetter(units[nameStart]) else {
            return false
        }
        let nameEnd = identifierEnd(from: nameStart)
        emit(.attribute, from: index, to: nameEnd)
        let pathStart = skipBlanks(from: nameEnd)
        if pathStart < length, units[pathStart] == ASCII.lessThan, let close = firstOnLine(ASCII.greaterThan, from: pathStart + 1) {
            emit(.string, from: pathStart, to: close + 1)
        }
        return true
    }

    /// `#fff` or `#00000080` inside a rule; outside one, `#id` is a selector.
    private mutating func scanHexColor() -> Bool {
        var end = index + 1
        while end < length, ASCII.isHexDigit(units[end]) {
            end += 1
        }
        guard [3, 4, 6, 8].contains(end - index - 1), end == length || !isIdentifierPart(units[end]) else {
            return false
        }
        emit(.number, from: index, to: end)
        return true
    }

    /// `$HOME`, `${PATH:-/bin}`, and the special parameters `$1`, `$@`, `$?`; `$(…)` is a command, not a variable.
    private mutating func scanBashVariable() -> Bool {
        guard index + 1 < length else {
            return false
        }
        let next = units[index + 1]
        let end: Int
        if next == ASCII.leftBrace {
            end = firstOnLine(ASCII.rightBrace, from: index + 2).map { $0 + 1 } ?? lineEnd(from: index + 2)
        } else if ASCII.isLetter(next) || next == ASCII.underscore {
            end = alphanumericEnd(from: index + 2)
        } else if ASCII.isDigit(next) || ASCII.specialParameters.contains(next) {
            end = index + 2
        } else {
            return false
        }
        emit(.keyword, from: index, to: end)
        return true
    }

    /// `:name`, but not the second colon of `A::B` or a hash key's `key:`.
    private mutating func scanRubySymbol() -> Bool {
        guard index + 1 < length, ASCII.isLetter(units[index + 1]) || units[index + 1] == ASCII.underscore else {
            return false
        }
        if index > 0, units[index - 1] == ASCII.colon || isIdentifierPart(units[index - 1]) {
            return false
        }
        emit(.keyword, from: index, to: identifierEnd(from: index + 2))
        return true
    }

    /// TOML's `[table]` or `[[array]]` opening a line; an array value never starts one.
    private mutating func scanTableHeader() -> Bool {
        guard let close = firstOnLine(ASCII.rightBracket, from: index + 1) else {
            return false
        }
        let end = close + 1 < length && units[close + 1] == ASCII.rightBracket ? close + 2 : close + 1
        emit(.tag, from: index, to: end)
        return true
    }

    /// A JavaScript regular expression literal (`/\/*/g`), read whole with its flags so a `/*` or quote inside it opens
    /// nothing: only where a value can start (`valueCanStart(before:)`), and only closed on its line, past escapes and
    /// `[…]` classes. Anywhere else `/` divides. One that never closes leaves the rest of its line to division, so a
    /// line of unclosed `(/` is read once, not once per slash.
    private mutating func scanRegularExpression() -> Bool {
        guard index >= regexAllowedFrom, valueCanStart(before: index) else {
            return false
        }
        var position = index + 1
        var inClass = false
        while position < length, !ASCII.isLineBreak(units[position]) {
            let unit = units[position]
            if unit == ASCII.backslash {
                // Not past the line's end: a literal never runs on to the next line.
                if position + 1 < length, ASCII.isLineBreak(units[position + 1]) {
                    break
                }
                position += 2
                continue
            }
            if unit == ASCII.leftBracket {
                inClass = true
            } else if unit == ASCII.rightBracket {
                inClass = false
            } else if unit == ASCII.slash, !inClass {
                // A closer a `/` or `*` follows is a comment's opener, after a `/` that wasn't a literal's.
                if position + 1 < length, units[position + 1] == ASCII.slash || units[position + 1] == ASCII.asterisk {
                    break
                }
                emit(.string, from: index, to: alphanumericEnd(from: position + 1))
                return true
            }
            position += 1
        }
        regexAllowedFrom = lineEnd(from: index)
        return false
    }

    /// Whether a value can start at `position`, which a regular expression is, rather than `/` dividing the value
    /// before it (`a / b`, `f(x) / 2`, `"s" / 2`, `i++ / 2`, TypeScript's `x! / 2`): at the text's start, after an
    /// operator, a comma, or an opening bracket, or after a keyword that takes a value (`return /x/`). Not after JSX's
    /// `<`, `}`, or `>`, which a closing tag (`</p>`), a self-closing one (`{x} />`), or an element's text (`<p>/docs`)
    /// follows; an arrow's `>` does take one.
    private func valueCanStart(before position: Int) -> Bool {
        var previous = position - 1
        while previous >= 0, ASCII.isBlank(units[previous]) || ASCII.isLineBreak(units[previous]) {
            previous -= 1
        }
        guard previous >= 0 else {
            return true
        }
        let unit = units[previous]
        guard isIdentifierPart(unit) else {
            let before = previous > 0 ? units[previous - 1] : ASCII.space
            switch unit {
            case ASCII.greaterThan:
                return before == ASCII.equals
            case ASCII.bang:
                // Not a shebang's (`#!/usr/bin/env node`).
                return !isIdentifierPart(before) && before != ASCII.rightParen && before != ASCII.rightBracket && before != ASCII.hash
            case ASCII.plus, ASCII.minus:
                return before != unit
            default:
                return ASCII.valueOpeners.contains(unit)
            }
        }
        var start = previous
        while start > 0, isIdentifierPart(units[start - 1]) {
            start -= 1
        }
        return Self.valueKeywords.contains(units, from: start, to: previous + 1)
    }

    /// The JavaScript keywords a regular expression follows in practice. Not the rest that take a value (`in`, `of`,
    /// `do`, `else`…), which JSX text holds as words (`Sign in / Register`).
    private static let valueKeywords = KeywordSet(["return", "typeof", "case", "throw", "yield", "await"])

    /// A Rust character literal (`'"'`, `'\''`, `'\u{1F600}'`), which Rust's lifetimes and labels (`'a`, `'outer:`)
    /// keep a `'` string rule from reading: those have no closing `'` right after their one character.
    private mutating func scanCharacterLiteral() -> Bool {
        let content = index + 1
        guard content < length, !ASCII.isLineBreak(units[content]) else {
            return false
        }
        if units[content] == ASCII.backslash {
            // `\'` escapes the quote, and the longest escape is `\u{10FFFF}`.
            guard content + 1 < length, !ASCII.isLineBreak(units[content + 1]) else {
                return false
            }
            var position = content + 2
            while position < min(length, content + 11), !ASCII.isLineBreak(units[position]) {
                if units[position] == ASCII.apostrophe {
                    emit(.string, from: index, to: position + 1)
                    return true
                }
                position += 1
            }
            return false
        }
        let close = content + (UTF16.isLeadSurrogate(units[content]) ? 2 : 1)
        guard close < length, units[close] == ASCII.apostrophe else {
            return false
        }
        emit(.string, from: index, to: close + 1)
        return true
    }

    /// YAML's `~` null, standing alone as a value; `~/path` is text.
    private mutating func scanYAMLNull() -> Bool {
        let next = index + 1
        guard index == 0 || !isIdentifierPart(units[index - 1]),
              next == length || ASCII.isBlank(units[next]) || ASCII.isLineBreak(units[next]) || ASCII.flowEnds.contains(units[next]) else {
            return false
        }
        emit(.keyword, from: index, to: next)
        return true
    }
}

extension ASCII {
    /// Bash's single-character special parameters after `$`: `@`, `*`, `#`, `?`, `$`, `!`, and `-`.
    static let specialParameters: [UInt16] = [0x40, 0x2A, 0x23, 0x3F, 0x24, 0x21, 0x2D]
    /// `,`, `]`, and `}`, which end a YAML flow value.
    static let flowEnds: [UInt16] = [0x2C, 0x5D, 0x7D]
    /// What a JavaScript value can follow besides `!`, `+`, `-`, and `=>` (`CodeScanner.valueCanStart`): `(`, `,`, `=`,
    /// `:`, `[`, `&`, `|`, `?`, `{`, `;`, `*`, `%`, `~`, and `^`.
    static let valueOpeners: [UInt16] = [0x28, 0x2C, 0x3D, 0x3A, 0x5B, 0x26, 0x7C, 0x3F, 0x7B, 0x3B, 0x2A, 0x25, 0x7E, 0x5E]
}
