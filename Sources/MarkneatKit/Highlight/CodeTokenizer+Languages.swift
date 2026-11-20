import Foundation

extension CodeLanguage {
    /// Each language `CodeTokenizer` reads, by its canonical fence name.
    enum Name: String, CaseIterable, Sendable {
        case swift, python, javascript, typescript, jsx, tsx, json, bash, ruby, rust, kotlin, java, yaml
        case cpp, objectivec, html, xml, css, sql, toml
        case golang = "go"
        case plainC = "c"
    }
}

extension CodeTokenizer {
    /// Fence names that mean a canonical one: file extensions and common spellings.
    static let aliases: [String: String] = [
        "py": "python",
        "js": "javascript", "mjs": "javascript", "cjs": "javascript",
        "ts": "typescript",
        "sh": "bash", "zsh": "bash", "shell": "bash",
        "rb": "ruby",
        "golang": "go",
        "rs": "rust",
        "kt": "kotlin", "kts": "kotlin",
        "yml": "yaml",
        "m": "objectivec", "mm": "objectivec", "objc": "objectivec", "objective-c": "objectivec", "obj-c": "objectivec",
        "c++": "cpp", "cc": "cpp", "cxx": "cpp", "hpp": "cpp", "hxx": "cpp",
        "htm": "html",
        "plist": "xml"
    ]
}

/// How one language reads, as `CodeScanner` needs it: openers to compare at each position, a keyword set, and switches
/// for the constructs read by hand (`CodeScanner+Extras.swift`).
///
/// A class, not a struct: a debug build copies `CodeScanner` whenever a mutating method calls a non-mutating one, and
/// retaining one reference there instead of each of these tables made tokenizing about twice as fast.
final class LanguageSpec: Sendable {
    let lineComments: [[UInt16]]
    let blockComments: [Delimiters]
    /// Tried in order, so a longer opener (`"""`) must come before its prefix (`"`).
    let strings: [StringRule]
    let keywords: KeywordSet
    /// Units besides letters, `_`, and non-ASCII that start an identifier: JS's `$` and CSS's `-`.
    let identifierStarts: [UInt16]
    /// What an `@name` is: an annotation in most languages, a keyword in CSS (`@media`), or nothing.
    let atKind: CodeTokenKind?
    /// What makes the string or name before it a key: JSON's and YAML's `:`, TOML's `=`.
    let keySeparator: UInt16?
    let features: Features
    /// HTML and XML, which `CodeScanner+Markup.swift` reads instead of the table.
    let isMarkup: Bool
    /// How each ASCII unit can begin a token, so the scanner tries openers only at units that start one; non-ASCII
    /// always begins an identifier.
    let starts: [UnitClass]
    /// Which ASCII units continue an identifier; non-ASCII always does.
    let parts: [Bool]

    /// `identifierParts` adds to letters, digits, and `_`: JS's `$`, CSS's `-`, and the `.` and `/` of YAML and TOML
    /// keys (`app.kubernetes.io/name`).
    init(
        lineComments: [String] = [],
        blockComments: [Delimiters] = [],
        strings: [StringRule] = [],
        keywords: KeywordSet = KeywordSet([]),
        identifierStarts: [UInt16] = [],
        identifierParts: [UInt16] = [],
        atKind: CodeTokenKind? = nil,
        keySeparator: UInt16? = nil,
        features: Features = [],
        isMarkup: Bool = false
    ) {
        self.lineComments = lineComments.map { Array($0.utf16) }
        self.blockComments = blockComments
        self.strings = strings
        self.keywords = keywords
        self.identifierStarts = identifierStarts
        self.atKind = atKind
        self.keySeparator = keySeparator
        self.features = features
        self.isMarkup = isMarkup
        let openers = self.lineComments + blockComments.map(\.open) + strings.map(\.open)
        var specials = openers.compactMap(\.first) + identifierStarts + (atKind == nil ? [] : [ASCII.atSign])
        for (feature, units) in Self.featureStarts where features.has(feature) {
            specials += units
        }
        starts = (0..<UInt16(128)).map { UnitClass(unit: $0, isSpecial: specials.contains($0)) }
        parts = (0..<UInt16(128)).map { ASCII.isLetter($0) || ASCII.isDigit($0) || $0 == ASCII.underscore || identifierParts.contains($0) }
    }

    /// The units each feature's constructs start with (`CodeScanner.scanExtra`).
    private static let featureStarts: [(Features, [UInt16])] = [
        (.rustAttributes, [ASCII.hash]), (.preprocessor, [ASCII.hash]), (.css, [ASCII.hash, ASCII.leftBrace, ASCII.rightBrace]),
        (.bashVariables, [ASCII.dollar]), (.rubySymbols, [ASCII.colon]), (.tableHeaders, [ASCII.leftBracket]),
        (.yamlNull, [ASCII.tilde]), (.regexLiterals, [ASCII.slash]), (.characterLiterals, [ASCII.apostrophe])
    ]

    struct Features: OptionSet, Sendable {
        let rawValue: Int

        /// `contains` without `SetAlgebra`'s generic path, which debug builds run unspecialized at every token.
        func has(_ feature: Features) -> Bool {
            rawValue & feature.rawValue != 0
        }

        /// `#` opens a comment only at a word's start (Bash, YAML).
        static let boundedComments = Features(rawValue: 1 << 0)
        /// Python's `f"…"`, `rb'…'`.
        static let stringPrefixes = Features(rawValue: 1 << 1)
        /// A name right before `(` is a keyword: CSS's `rgb(`, SQL's `COUNT(`.
        static let functionCalls = Features(rawValue: 1 << 2)
        static let rustAttributes = Features(rawValue: 1 << 3)
        static let preprocessor = Features(rawValue: 1 << 4)
        static let bashVariables = Features(rawValue: 1 << 5)
        static let rubySymbols = Features(rawValue: 1 << 6)
        /// A name at a line's start before `: ` (YAML).
        static let yamlKeys = Features(rawValue: 1 << 7)
        /// A name before `keySeparator` (TOML).
        static let bareKeys = Features(rawValue: 1 << 8)
        /// `[table]` at a line's start (TOML).
        static let tableHeaders = Features(rawValue: 1 << 9)
        static let yamlNull = Features(rawValue: 1 << 10)
        static let dates = Features(rawValue: 1 << 11)
        /// Rule depth, properties, hex colors, and `%` units.
        static let css = Features(rawValue: 1 << 12)
        /// JavaScript's `/…/` regular expressions.
        static let regexLiterals = Features(rawValue: 1 << 13)
        /// Rust's `'c'` characters.
        static let characterLiterals = Features(rawValue: 1 << 14)
    }
}

/// How an ASCII unit can begin a token.
enum UnitClass: Sendable {
    case blank, lineBreak, identifier, digit, other
    /// The first unit of a comment or string opener, of an identifier the language starts specially, or of a construct
    /// `CodeScanner+Extras.swift` reads.
    case special

    init(unit: UInt16, isSpecial: Bool) {
        if isSpecial {
            self = .special
        } else if ASCII.isLetter(unit) || unit == ASCII.underscore {
            self = .identifier
        } else if ASCII.isDigit(unit) {
            self = .digit
        } else if ASCII.isLineBreak(unit) {
            self = .lineBreak
        } else {
            self = ASCII.isBlank(unit) ? .blank : .other
        }
    }
}

/// A comment's opener and closer.
struct Delimiters: Sendable {
    let open: [UInt16]
    let close: [UInt16]

    init(_ open: String, _ close: String) {
        self.open = Array(open.utf16)
        self.close = Array(close.utf16)
    }
}

/// One kind of string literal.
struct StringRule: Sendable {
    let open: [UInt16]
    let close: [UInt16]
    /// The closer's first unit, compared before the whole closer on each unit inside the string.
    let closeFirst: UInt16
    /// Whether a backslash escapes the unit after it.
    let escapes: Bool
    /// Whether the string runs across lines to its closer (or the text's end); a single-line one ends with its line.
    let multiline: Bool
    /// Whether the opener counts only outside a word, so an apostrophe in `don't` stays text.
    let needsBoundary: Bool

    init(_ delimiter: String, escapes: Bool = true, multiline: Bool = false, needsBoundary: Bool = false) {
        open = Array(delimiter.utf16)
        close = open
        closeFirst = open.first ?? 0
        self.escapes = escapes
        self.multiline = multiline
        self.needsBoundary = needsBoundary
    }
}

extension LanguageSpec {
    static func spec(for name: CodeLanguage.Name) -> LanguageSpec {
        switch name {
        case .swift: swift
        case .python: python
        case .javascript, .jsx: javascript
        case .typescript, .tsx: typescript
        case .json: json
        case .bash: bash
        case .ruby: ruby
        case .golang: golang
        case .rust: rust
        case .kotlin: kotlin
        case .java: java
        case .yaml: yaml
        case .plainC: plainC
        case .cpp: cpp
        case .objectivec: objectiveC
        case .html, .xml: markup
        case .css: css
        case .sql: sql
        case .toml: toml
        }
    }

    private static let slashComments = ["//"]
    private static let hashComments = ["#"]
    private static let starComments = [Delimiters("/*", "*/")]
    private static let tripleDouble = StringRule("\"\"\"", multiline: true)
    private static let double = StringRule("\"")
    private static let single = StringRule("'")

    static let swift = LanguageSpec(
        lineComments: slashComments, blockComments: starComments, strings: [tripleDouble, double],
        keywords: KeywordSet(Keywords.swift), atKind: .attribute
    )
    static let python = LanguageSpec(
        lineComments: hashComments, strings: [tripleDouble, StringRule("'''", multiline: true), double, single],
        keywords: KeywordSet(Keywords.python), atKind: .attribute, features: .stringPrefixes
    )
    static let javascript = javaScriptFamily(Keywords.javascript)
    static let typescript = javaScriptFamily(Keywords.javascript + Keywords.typescript)
    /// JSON plus JSONC's comments, which can't misread anything in plain JSON.
    static let json = LanguageSpec(
        lineComments: slashComments, blockComments: starComments, strings: [double],
        keywords: KeywordSet(["true", "false", "null"]), keySeparator: ASCII.colon
    )
    static let bash = LanguageSpec(
        lineComments: hashComments, strings: [double, StringRule("'", escapes: false)],
        keywords: KeywordSet(Keywords.bash), features: [.boundedComments, .bashVariables]
    )
    static let ruby = LanguageSpec(
        lineComments: hashComments, strings: [double, single], keywords: KeywordSet(Keywords.ruby), features: .rubySymbols
    )
    static let golang = LanguageSpec(
        lineComments: slashComments, blockComments: starComments,
        strings: [StringRule("`", escapes: false, multiline: true), double, single], keywords: KeywordSet(Keywords.golang)
    )
    /// No `'` strings: a lifetime (`'a`) would open one. Character literals are read by hand.
    static let rust = LanguageSpec(
        lineComments: slashComments, blockComments: starComments, strings: [double],
        keywords: KeywordSet(Keywords.rust), features: [.rustAttributes, .characterLiterals]
    )
    /// Kotlin's `"""` strings are raw.
    static let kotlin = LanguageSpec(
        lineComments: slashComments, blockComments: starComments,
        strings: [StringRule("\"\"\"", escapes: false, multiline: true), double, single],
        keywords: KeywordSet(Keywords.kotlin), atKind: .attribute
    )
    static let java = LanguageSpec(
        lineComments: slashComments, blockComments: starComments, strings: [tripleDouble, double, single],
        keywords: KeywordSet(Keywords.java), atKind: .attribute
    )
    static let yaml = LanguageSpec(
        lineComments: hashComments,
        strings: [StringRule("\"", needsBoundary: true), StringRule("'", escapes: false, needsBoundary: true)],
        keywords: KeywordSet(["true", "false", "null", "True", "False", "Null", "TRUE", "FALSE", "NULL"]),
        identifierParts: [ASCII.minus, ASCII.dot, ASCII.slash], keySeparator: ASCII.colon,
        features: [.boundedComments, .yamlKeys, .yamlNull]
    )
    static let plainC = cFamily(Keywords.plainC)
    static let cpp = cFamily(Keywords.plainC + Keywords.cpp)
    static let objectiveC = cFamily(Keywords.plainC + Keywords.objectiveC, atKind: .attribute)
    static let markup = LanguageSpec(isMarkup: true)
    static let css = LanguageSpec(
        blockComments: starComments, strings: [double, single],
        keywords: KeywordSet(["important", "inherit", "initial", "unset", "revert"]),
        identifierStarts: [ASCII.minus], identifierParts: [ASCII.minus], atKind: .keyword, features: [.css, .functionCalls]
    )
    static let sql = LanguageSpec(
        lineComments: ["--"], blockComments: starComments,
        strings: [single, double, StringRule("`", escapes: false)],
        keywords: KeywordSet(Keywords.sql, foldsCase: true), features: .functionCalls
    )
    static let toml = LanguageSpec(
        lineComments: hashComments,
        strings: [
            tripleDouble, StringRule("'''", escapes: false, multiline: true), double, StringRule("'", escapes: false)
        ],
        keywords: KeywordSet(["true", "false", "inf", "nan"]), identifierParts: [ASCII.minus, ASCII.dot],
        keySeparator: ASCII.equals, features: [.bareKeys, .tableHeaders, .dates]
    )

    /// JavaScript and TypeScript, with or without JSX: an apostrophe inside a word (JSX's `Don't`) opens no string.
    private static func javaScriptFamily(_ keywords: [String]) -> LanguageSpec {
        LanguageSpec(
            lineComments: slashComments, blockComments: starComments,
            strings: [double, StringRule("'", needsBoundary: true), StringRule("`", multiline: true)],
            keywords: KeywordSet(keywords), identifierStarts: [ASCII.dollar], identifierParts: [ASCII.dollar],
            features: .regexLiterals
        )
    }

    private static func cFamily(_ keywords: [String], atKind: CodeTokenKind? = nil) -> LanguageSpec {
        LanguageSpec(
            lineComments: slashComments, blockComments: starComments, strings: [double, single],
            keywords: KeywordSet(keywords), atKind: atKind, features: .preprocessor
        )
    }
}
