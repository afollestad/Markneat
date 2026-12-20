import Foundation

/// A language's keywords in an open-addressed hash table over their UTF-16 units.
///
/// Checking an identifier allocates no `String` and goes through no generic `Set` or `Hashable` code, which debug builds
/// run unspecialized; with one lookup per identifier, that difference was most of a debug build's tokenizing time.
struct KeywordSet: Sendable {
    /// Every keyword's units end to end; keyword `n` spans `offsets[n]..<offsets[n + 1]`.
    private let letters: [UInt16]
    private let offsets: [Int]
    /// Keyword indices by hash, -1 where empty. At most a quarter full, so a miss usually ends at its first probe.
    private let slots: [Int]
    private let shortest: Int
    private let longest: Int
    /// SQL's keywords match in any case; every other language's are case-sensitive.
    private let foldsCase: Bool

    init(_ words: [String], foldsCase: Bool = false) {
        let unique = Set(words.map { foldsCase ? $0.lowercased() : $0 }).sorted()
        var letters: [UInt16] = []
        var offsets = [0]
        for word in unique {
            letters += word.utf16
            offsets.append(letters.count)
        }
        var capacity = 16
        while capacity < unique.count * 4 {
            capacity *= 2
        }
        var slots = [Int](repeating: -1, count: capacity)
        for word in unique.indices {
            var slot = Self.hash(letters, from: offsets[word], to: offsets[word + 1], foldsCase: false) & (capacity - 1)
            while slots[slot] >= 0 {
                slot = (slot + 1) & (capacity - 1)
            }
            slots[slot] = word
        }
        self.letters = letters
        self.offsets = offsets
        self.slots = slots
        shortest = unique.map(\.utf16.count).min() ?? 1
        longest = unique.map(\.utf16.count).max() ?? 0
        self.foldsCase = foldsCase
    }

    func contains(_ units: [UInt16], from start: Int, to end: Int) -> Bool {
        guard end - start >= shortest, end - start <= longest else {
            return false
        }
        let mask = slots.count - 1
        var slot = Self.hash(units, from: start, to: end, foldsCase: foldsCase) & mask
        while slots[slot] >= 0 {
            if isWord(slots[slot], in: units, from: start, to: end) {
                return true
            }
            slot = (slot + 1) & mask
        }
        return false
    }

    private func isWord(_ word: Int, in units: [UInt16], from start: Int, to end: Int) -> Bool {
        var letter = offsets[word]
        guard offsets[word + 1] - letter == end - start else {
            return false
        }
        var position = start
        while position < end {
            if Self.folded(units[position], foldsCase) != letters[letter] {
                return false
            }
            position += 1
            letter += 1
        }
        return true
    }

    /// FNV-1a over the units, in `UInt64`: older watches' `Int` has 32 bits, too few for FNV's 64-bit constants.
    private static func hash(_ units: [UInt16], from start: Int, to end: Int, foldsCase: Bool) -> Int {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        var position = start
        while position < end {
            hash = (hash ^ UInt64(folded(units[position], foldsCase))) &* 0x100_0000_01B3
            position += 1
        }
        return Int(truncatingIfNeeded: hash)
    }

    private static func folded(_ unit: UInt16, _ foldsCase: Bool) -> UInt16 {
        foldsCase && ASCII.isLetter(unit) ? unit | 0x20 : unit
    }
}

/// Each language's keywords and literals, matched whole against identifiers.
enum Keywords {
    static let swift = [
        "func", "var", "let", "if", "else", "for", "while", "guard", "return", "class", "struct", "enum", "protocol",
        "import", "extension", "public", "private", "internal", "static", "final", "override", "init", "deinit", "self",
        "Self", "super", "throws", "rethrows", "throw", "try", "catch", "do", "in", "as", "is", "nil", "true", "false",
        "where", "case", "switch", "break", "continue", "fallthrough", "default", "typealias", "associatedtype", "lazy",
        "weak", "unowned", "mutating", "nonmutating", "fileprivate", "open", "some", "any", "async", "await", "defer",
        "repeat", "required", "convenience", "inout", "subscript", "operator", "precedencegroup", "actor", "nonisolated",
        "indirect"
    ]

    static let python = [
        "def", "class", "if", "elif", "else", "for", "while", "return", "import", "from", "as", "try", "except",
        "finally", "raise", "with", "in", "is", "not", "and", "or", "True", "False", "None", "lambda", "pass", "break",
        "continue", "yield", "global", "nonlocal", "async", "await", "del", "assert"
    ]

    static let javascript = [
        "function", "var", "let", "const", "if", "else", "for", "while", "do", "return", "class", "extends", "import",
        "export", "from", "as", "try", "catch", "finally", "throw", "switch", "case", "default", "break", "continue",
        "new", "delete", "this", "super", "typeof", "instanceof", "void", "in", "of", "null", "undefined", "true",
        "false", "async", "await", "yield", "static", "enum", "debugger", "with"
    ]

    static let typescript = [
        "interface", "type", "namespace", "readonly", "public", "private", "protected", "abstract", "implements",
        "declare", "keyof", "satisfies", "any", "unknown", "never", "string", "number", "boolean"
    ]

    static let bash = [
        "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "in", "select",
        "function", "return", "exit", "break", "continue", "export", "local", "readonly", "declare"
    ]

    static let ruby = [
        "def", "end", "class", "module", "if", "elsif", "else", "unless", "for", "while", "until", "do", "return",
        "require", "require_relative", "include", "extend", "begin", "rescue", "ensure", "raise", "yield", "lambda",
        "proc", "self", "nil", "true", "false", "and", "or", "not", "in", "when", "case", "then", "break", "next",
        "redo", "retry", "super"
    ]

    static let golang = [
        "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for", "func", "go",
        "goto", "if", "import", "interface", "map", "package", "range", "return", "select", "struct", "switch", "type",
        "var", "true", "false", "nil", "iota"
    ]

    static let rust = [
        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern", "false", "fn",
        "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return", "self",
        "Self", "static", "struct", "super", "trait", "true", "type", "union", "unsafe", "use", "where", "while"
    ]

    static let kotlin = [
        "abstract", "as", "break", "by", "catch", "class", "companion", "const", "constructor", "continue",
        "crossinline", "data", "do", "else", "enum", "false", "final", "finally", "for", "fun", "if", "import", "in",
        "infix", "init", "inline", "inner", "interface", "internal", "is", "lateinit", "noinline", "null", "object",
        "open", "operator", "out", "override", "package", "private", "protected", "public", "reified", "return",
        "sealed", "super", "suspend", "this", "throw", "true", "try", "typealias", "val", "var", "vararg", "when",
        "where", "while"
    ]

    static let java = [
        "abstract", "assert", "boolean", "break", "byte", "case", "catch", "char", "class", "const", "continue",
        "default", "do", "double", "else", "enum", "extends", "final", "finally", "float", "for", "goto", "if",
        "implements", "import", "instanceof", "int", "interface", "long", "native", "new", "package", "private",
        "protected", "public", "return", "short", "static", "strictfp", "super", "switch", "synchronized", "this",
        "throw", "throws", "transient", "try", "void", "volatile", "while", "true", "false", "null", "var", "record",
        "yield", "sealed", "permits"
    ]

    static let plainC = [
        "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum", "extern",
        "float", "for", "goto", "if", "inline", "int", "long", "register", "restrict", "return", "short", "signed",
        "sizeof", "static", "struct", "switch", "typedef", "union", "unsigned", "void", "volatile", "while", "_Bool",
        "_Complex", "_Imaginary", "bool", "true", "false", "NULL"
    ]

    static let cpp = [
        "alignas", "alignof", "and", "and_eq", "asm", "bitand", "bitor", "catch", "char16_t", "char32_t", "class",
        "compl", "concept", "constexpr", "const_cast", "decltype", "delete", "dynamic_cast", "explicit", "export",
        "friend", "mutable", "namespace", "new", "noexcept", "not", "not_eq", "nullptr", "operator", "or", "or_eq",
        "private", "protected", "public", "reinterpret_cast", "requires", "static_assert", "static_cast", "template",
        "this", "thread_local", "throw", "try", "typename", "using", "virtual", "xor", "xor_eq"
    ]

    static let objectiveC = [
        "id", "instancetype", "nil", "Nil", "YES", "NO", "self", "super", "atomic", "nonatomic", "strong", "weak",
        "copy", "assign", "readonly", "readwrite", "nullable", "nonnull"
    ]

    static let sql = [
        "select", "from", "where", "join", "inner", "left", "right", "full", "outer", "cross", "natural", "on", "using",
        "group", "by", "order", "asc", "desc", "having", "limit", "offset", "insert", "into", "values", "update", "set",
        "delete", "create", "alter", "drop", "truncate", "table", "view", "index", "primary", "key", "foreign",
        "references", "constraint", "unique", "default", "and", "or", "not", "null", "is", "in", "like", "between",
        "exists", "case", "when", "then", "else", "end", "as", "distinct", "union", "intersect", "except", "all", "with",
        "recursive", "transaction", "begin", "commit", "rollback", "returning", "if", "true", "false"
    ]
}
