import Foundation

/// Front matter read as the rendered view's header shows it: its top-level fields, each value text, the `tags` list, or
/// YAML the header leaves as written (`Value.fixed`). Front matter that isn't a mapping of such fields
/// reads as nil, and shows as its YAML.
///
/// It keeps the text's lines, so an edit (`applying(_:)`) rewrites only the lines it changes and every other byte stays,
/// but for lines of only spaces and tabs just after them (`blankSpaces`).
public struct FrontMatterFields: Sendable, Equatable {
    /// A field by its key and how many fields before it share that key: edits that add or remove lines above it leave
    /// it naming the same field.
    public struct FieldID: Sendable, Hashable {
        public let key: String
        public let occurrence: Int
    }

    public enum Value: Sendable, Equatable {
        case text(String)
        /// Each tag once, by `tagKey(_:)`, spelled as first written.
        case tags([String])
        /// YAML the header shows but doesn't edit, on one line.
        case fixed(String)
    }

    public struct Field: Sendable, Equatable {
        public let id: FieldID
        public let value: Value
        /// The text's lines the field holds: its key's and any it continues on.
        let lines: Range<Int>
        let layout: Layout

        public var key: String {
            id.key
        }
    }

    /// How a field's value is written, for rewriting it in kind.
    enum Layout: Sendable, Equatable {
        /// One scalar after the key, or none.
        case scalar(Inline)
        /// A `|` or `|-` block (`Inline.raw`), its lines at `indent`.
        case literal(Inline, indent: String)
        /// `tags: [a, b]`, keeping each item as written and the list's spacing.
        case flowTags(Inline, items: [TagItem<String>], separator: String, padding: String)
        /// `tags:` over `- a` lines.
        case blockTags(items: [TagItem<Int>], prefix: String)
        /// `tags: a, b` or `tags: a b`, plain or quoted.
        case bareTags(Inline, separator: String)
        case fixed
    }

    /// A list item where it's written (its text in a flow list, its line in a block list) and the tag it reads as, nil
    /// for one the header can't read, which edits leave as written.
    struct TagItem<Place: Sendable & Equatable>: Sendable, Equatable {
        let place: Place
        let tag: String?
    }

    /// A key line taken apart around its value.
    struct Inline: Sendable, Equatable {
        /// The line up to the value: key, colon, and the space after it.
        let head: String
        /// The value as written.
        let raw: String
        /// What follows the value: spaces and a comment.
        let tail: String
        let style: YAMLScalar.Style
    }

    /// Bumped when what reads as a field or tag changes, so tags kept from an older reading are read again.
    public static let version = 1
    /// The most fields the header shows; past it, front matter shows as its YAML.
    static let fieldLimit = 100

    /// The text's lines, fences included.
    let lines: [String]
    public let fields: [Field]

    init(lines: [String], fields: [Field]) {
        self.lines = lines
        self.fields = fields
    }

    /// Reads front matter's text, fences included, or nil when it isn't a mapping of fields the header can show.
    public init?(reading text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2, Self.trimmedEnd(lines[0]) == "---", ["---", "..."].contains(Self.trimmedEnd(lines[lines.count - 1])) else {
            return nil
        }
        var entries: [Entry] = []
        for index in 1..<(lines.count - 1) {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let first = line.first else {
                continue
            }
            if first == " " || first == "\t" {
                // Indented: more of the field above, comments and blank lines included (a block scalar holds them).
                guard !entries.isEmpty else {
                    return nil
                }
                if !trimmed.isEmpty {
                    entries[entries.count - 1].last = index
                }
            } else if trimmed.isEmpty || first == "#" {
                continue
            } else if line == "-" || line.hasPrefix("- ") {
                // A sequence's item at the margin belongs to a key with no value of its own; otherwise the YAML is a list.
                guard let entry = entries.last, entry.inline.raw.isEmpty else {
                    return nil
                }
                entries[entries.count - 1].last = index
            } else {
                guard entries.count < Self.fieldLimit, let (key, inline) = Self.keyLine(line) else {
                    return nil
                }
                entries.append(Entry(line: index, key: key, inline: inline, last: index))
            }
        }
        self.lines = lines
        var occurrences: [String: Int] = [:]
        fields = entries.map { entry in
            let id = FieldID(key: entry.key, occurrence: occurrences[entry.key, default: 0])
            occurrences[entry.key] = id.occurrence + 1
            return Self.field(id, inline: entry.inline, lines: entry.line..<(entry.last + 1), in: lines)
        }
    }

    /// The `title` field's text, when it has one.
    public var title: String? {
        for field in fields where field.key.lowercased() == "title" {
            guard case .text(let text) = field.value else {
                return nil
            }
            let title = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return title.isEmpty ? nil : title.joined(separator: " ")
        }
        return nil
    }

    /// The tags field, when the front matter has one the header can edit.
    public var tagField: Field? {
        fields.first { Self.isTagsKey($0.key) && $0.layout != .fixed }
    }

    public var tags: [String] {
        if case .tags(let tags) = tagField?.value {
            return tags
        }
        return []
    }

    /// What tells two tags apart: case is ignored.
    public static func tagKey(_ tag: String) -> String {
        tag.lowercased()
    }

    static func isTagsKey(_ key: String) -> Bool {
        key.lowercased() == "tags"
    }

    static func trimmedEnd(_ line: String) -> Substring {
        var line = Substring(line)
        while let last = line.last, last == " " || last == "\t" {
            line.removeLast()
        }
        return line
    }

    /// A key at the margin and its line taken apart, or nil when the line isn't `key: value`.
    private static func keyLine(_ line: String) -> (String, Inline)? {
        let text = Substring(line)
        let key: String
        var index: Substring.Index
        if text.first == "\"" || text.first == "'" {
            guard let quoted = YAMLScalar.readQuoted(text, from: text.startIndex) else {
                return nil
            }
            key = quoted.value
            index = quoted.end
            while index < text.endIndex, text[index] == " " || text[index] == "\t" {
                index = text.index(after: index)
            }
            guard index < text.endIndex, text[index] == ":" else {
                return nil
            }
        } else {
            guard let colon = separator(in: text), YAMLScalar.readsAsPlain(String(text[..<colon])) else {
                return nil
            }
            key = String(text[..<colon]).trimmingCharacters(in: .whitespaces)
            index = colon
        }
        index = text.index(after: index)
        guard index == text.endIndex || text[index] == " " || text[index] == "\t", !key.isEmpty else {
            return nil
        }
        while index < text.endIndex, text[index] == " " || text[index] == "\t" {
            index = text.index(after: index)
        }
        return (key, inline(head: text[..<index], rest: text[index...]))
    }

    /// The colon that ends a plain key: the first followed by a space, a tab, or the line's end.
    private static func separator(in text: Substring) -> Substring.Index? {
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            if text[index] == ":", next == text.endIndex || text[next] == " " || text[next] == "\t" {
                return index
            }
            index = next
        }
        return nil
    }

    /// The value after a key's colon (or a list item's dash) and the comment after it.
    static func inline(head: Substring, rest: Substring) -> Inline {
        if let first = rest.first, first == "\"" || first == "'" {
            if let quoted = YAMLScalar.readQuoted(rest, from: rest.startIndex) {
                let after = rest[quoted.end...]
                let trimmed = after.drop { $0 == " " || $0 == "\t" }
                if trimmed.isEmpty || (trimmed.first == "#" && trimmed.count < after.count) {
                    return Inline(head: String(head), raw: String(rest[..<quoted.end]), tail: String(after), style: first == "'" ? .single : .double)
                }
            }
            // Unclosed, or text after the closing quote: plain text starting with a quote, which `readsAsPlain` refuses.
            return Inline(head: String(head), raw: String(rest), tail: "", style: .plain)
        }
        let comment = commentStart(in: rest)
        var end = comment
        while end > rest.startIndex, rest[rest.index(before: end)] == " " || rest[rest.index(before: end)] == "\t" {
            end = rest.index(before: end)
        }
        return Inline(head: String(head), raw: String(rest[..<end]), tail: String(rest[end...]), style: .plain)
    }

    /// Where a comment starts in a plain value: a `#` at its start (the key's space came before it) or after a space,
    /// outside a `[…]` item's quotes.
    private static func commentStart(in rest: Substring) -> Substring.Index {
        let isFlow = rest.first == "["
        var previous: Character = " "
        var quote: Character?
        var escaped = false
        // As in `flowItems`, only an item's first character opens quotes.
        var itemStarted = false
        for index in rest.indices {
            let character = rest[index]
            if let open = quote {
                let next = rest.index(after: index)
                if escaped {
                    escaped = false
                } else if character == "\\" && open == "\"" || character == "'" && open == "'" && next < rest.endIndex && rest[next] == "'" {
                    escaped = true
                } else if character == open {
                    quote = nil
                }
            } else if isFlow, character == "\"" || character == "'", !itemStarted {
                quote = character
            } else if character == "#", previous == " " || previous == "\t" {
                return index
            }
            if isFlow, character == "[" || character == "," {
                itemStarted = quote != nil
            } else if !character.isWhitespace {
                itemStarted = true
            }
            previous = character
        }
        return rest.endIndex
    }

    /// The scalar `inline` holds, nil for one the header can't show. A YAML null reads as nothing.
    static func scalar(_ inline: Inline) -> String? {
        switch inline.style {
        case .single, .double:
            guard let quoted = YAMLScalar.readQuoted(Substring(inline.raw), from: inline.raw.startIndex) else {
                return nil
            }
            return quoted.value
        case .plain:
            guard YAMLScalar.readsAsPlain(inline.raw) else {
                return nil
            }
            return YAMLScalar.nulls.contains(inline.raw) ? "" : inline.raw
        }
    }

    /// The scalar `inline` holds as a tag: none holds a line break.
    private static func tagScalar(_ inline: Inline) -> String? {
        scalar(inline).flatMap { $0.contains("\n") ? nil : $0 }
    }

    private static func field(_ id: FieldID, inline: Inline, lines range: Range<Int>, in lines: [String]) -> Field {
        let continued = range.dropFirst().filter { index in
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }
        func fixed() -> Field {
            let shown = ([inline.raw] + continued.map { lines[$0].trimmingCharacters(in: .whitespaces) }).filter { !$0.isEmpty }
            return Field(id: id, value: .fixed(shown.joined(separator: " ")), lines: range, layout: .fixed)
        }
        let isTags = isTagsKey(id.key)
        if !isTags, inline.style == .plain, inline.raw == "|" || inline.raw == "|-" {
            guard let block = literalBlock(range.dropFirst().map { lines[$0] }) else {
                return fixed()
            }
            return Field(id: id, value: .text(block.text), lines: range, layout: .literal(inline, indent: block.indent))
        }
        if !continued.isEmpty {
            guard isTags, inline.raw.isEmpty, let block = blockTags(continued, in: lines) else {
                return fixed()
            }
            let tags = unique(block.items.compactMap(\.tag))
            return Field(id: id, value: .tags(tags), lines: range, layout: .blockTags(items: block.items, prefix: block.prefix))
        }
        if isTags, inline.style == .plain, inline.raw.hasPrefix("[") {
            guard let flow = flowItems(inline.raw) else {
                return fixed()
            }
            let layout = Layout.flowTags(inline, items: flow.items, separator: flow.separator, padding: flow.padding)
            return Field(id: id, value: .tags(unique(flow.items.compactMap(\.tag))), lines: range, layout: layout)
        }
        guard let value = isTags ? tagScalar(inline) : scalar(inline) else {
            return fixed()
        }
        guard isTags else {
            return Field(id: id, value: .text(value), lines: range, layout: .scalar(inline))
        }
        return Field(id: id, value: .tags(unique(bareTags(value))), lines: range, layout: .bareTags(inline, separator: bareSeparator(value)))
    }

    /// A `|` block's text, without the line break that ends it, and its lines' indent (two spaces for none); nil for
    /// lines YAML reads otherwise or not at all.
    private static func literalBlock(_ lines: [String]) -> (text: String, indent: String)? {
        let isBlank = { (line: String) in line.allSatisfy { $0 == " " } }
        guard let first = lines.first(where: { !isBlank($0) }) else {
            return ("", "  ")
        }
        let indent = String(first.prefix { $0 == " " })
        // libyaml (Jekyll's) rejects a tab after the first line's indent.
        guard !indent.isEmpty, first.dropFirst(indent.count).first != "\t" else {
            return nil
        }
        var text: [Substring] = []
        var started = false
        for line in lines {
            if isBlank(line) {
                // Before the block's first line, more spaces than its indent is an error in YAML.
                guard started || line.count <= indent.count else {
                    return nil
                }
            } else {
                guard line.hasPrefix(indent) else {
                    return nil
                }
                started = true
            }
            text.append(line.dropFirst(indent.count))
        }
        return (text.joined(separator: "\n"), indent)
    }

    /// A one-line `[…]`'s items, the text between the first two (`, `), and the space inside its brackets.
    private static func flowItems(_ raw: String) -> FlowList? {
        guard raw.hasSuffix("]"), raw.count >= 2 else {
            return nil
        }
        let inner = raw.dropFirst().dropLast()
        let padding = String(inner.prefix { $0 == " " })
        var items: [String] = []
        var separators: [String] = []
        var current = ""
        var quote: Character?
        var index = inner.startIndex
        while index < inner.endIndex {
            let character = inner[index]
            if let open = quote {
                current.append(character)
                if character == "\\", open == "\"", inner.index(after: index) < inner.endIndex {
                    index = inner.index(after: index)
                    current.append(inner[index])
                } else if character == open {
                    quote = nil
                }
            } else if (character == "\"" || character == "'") && current.allSatisfy(\.isWhitespace) {
                // Only an item's first character opens quotes: `it's` is plain.
                quote = character
                current.append(character)
            } else if "[]{}".contains(character) {
                return nil
            } else if character == "," {
                let next = inner[inner.index(after: index)...].prefix { $0 == " " }
                separators.append("," + next)
                items.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                index = next.endIndex
                continue
            } else {
                current.append(character)
            }
            index = inner.index(after: index)
        }
        guard quote == nil else {
            return nil
        }
        items.append(current.trimmingCharacters(in: .whitespaces))
        // `[]` and a trailing comma's empty item hold no tag.
        items.removeAll { $0.isEmpty }
        let tagged = items.map { item in
            TagItem(place: item, tag: tagScalar(inline(head: "", rest: Substring(item))).flatMap { $0.isEmpty ? nil : $0 })
        }
        return FlowList(items: tagged, separator: separators.first ?? ", ", padding: padding)
    }

    /// `- a` lines' tags and the prefix a new one takes (the first written item's), or nil when any line isn't one tag
    /// or the items' dashes don't line up.
    private static func blockTags(_ indices: [Int], in lines: [String]) -> (items: [TagItem<Int>], prefix: String)? {
        var items: [TagItem<Int>] = []
        var dash: Substring?
        var prefix: String?
        for index in indices {
            let line = Substring(lines[index])
            let indent = line.prefix { $0 == " " }
            let rest = line[indent.endIndex...]
            guard rest.hasPrefix("- ") || rest == "-", dash == nil || dash == line[...indent.endIndex] else {
                return nil
            }
            dash = line[...indent.endIndex]
            let space = rest.dropFirst().prefix { $0 == " " }
            guard let tag = tagScalar(inline(head: "", rest: line[space.endIndex...])) else {
                return nil
            }
            if prefix == nil, !tag.isEmpty {
                prefix = String(line[..<space.endIndex])
            }
            items.append(TagItem(place: index, tag: tag.isEmpty ? nil : tag))
        }
        // Items with no text yet (`  -`) show no spacing to copy: a new one gets one space.
        return dash.map { (items, prefix ?? $0 + " ") }
    }

    /// Tags written as one string: Obsidian separates them with commas; Jekyll, which allows no comma in one, with spaces.
    static func bareTags(_ value: String) -> [String] {
        let separators: CharacterSet = value.contains(",") ? [","] : .whitespaces
        return value.components(separatedBy: separators).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func bareSeparator(_ value: String) -> String {
        guard let comma = value.firstIndex(of: ",") else {
            return " "
        }
        return "," + value[value.index(after: comma)...].prefix { $0 == " " }
    }

    private static func unique(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        return tags.filter { seen.insert(tagKey($0)).inserted }
    }

    /// A key line read, and the last line the field continues on.
    private struct Entry {
        let line: Int
        let key: String
        let inline: Inline
        var last: Int
    }

    private struct FlowList {
        let items: [TagItem<String>]
        let separator: String
        let padding: String
    }
}
