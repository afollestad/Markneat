import Foundation

/// A change the front matter header makes.
public enum FrontMatterEdit: Sendable, Equatable {
    case setValue(FrontMatterFields.FieldID, value: String)
    case addField(name: String, value: String)
    case removeField(FrontMatterFields.FieldID)
    case addTag(String)
    /// Removes every tag `FrontMatterFields.tagKey(_:)` reads as this one.
    case removeTag(String)
}

extension FrontMatterFields {
    /// Front matter made for `edit` in a document that has none; nil for edits that only change what's there.
    static func creating(_ edit: FrontMatterEdit) -> String? {
        FrontMatterFields(lines: ["---", "---"], fields: []).applying(edit)
    }

    /// The text after `edit`, or nil when it changes nothing or no longer applies (a field another edit removed).
    func applying(_ edit: FrontMatterEdit) -> String? {
        var lines = lines
        switch edit {
        case .setValue(let id, let value):
            guard let field = field(id), case .text(let old) = field.value, old != value,
                  let written = Self.lines(of: field, holding: value, in: lines) else {
                return nil
            }
            lines.replaceSubrange(field.lines, with: written)
            Self.blankSpaces(in: &lines, from: field.lines.lowerBound + written.count)
        case .addField(let name, let value):
            guard let added = newFieldLines(name: name, value: value) else {
                return nil
            }
            lines.insert(contentsOf: added, at: insertionLine)
            Self.blankSpaces(in: &lines, from: insertionLine + added.count)
        case .removeField(let id):
            guard let field = field(id) else {
                return nil
            }
            lines.removeSubrange(field.lines)
            Self.blankSpaces(in: &lines, from: field.lines.lowerBound)
        case .addTag(let tag):
            guard let added = adding(tag.trimmingCharacters(in: .whitespaces), to: lines) else {
                return nil
            }
            lines = added
        case .removeTag(let tag):
            guard let field = tagField, case .tags(let tags) = field.value, tags.contains(where: { Self.tagKey($0) == Self.tagKey(tag) }) else {
                return nil
            }
            lines = removing(Self.tagKey(tag), from: field, in: lines)
        }
        // A `---` with a blank line after it reads as a divider, not front matter.
        while lines.count > 2, lines[1].trimmingCharacters(in: .whitespaces).isEmpty {
            lines.remove(at: 1)
        }
        return lines.joined(separator: "\n")
    }

    func field(_ id: FieldID) -> Field? {
        fields.first { $0.id == id }
    }

    /// Whether a new field fits: one past `fieldLimit` would show the front matter as its YAML.
    private var hasRoom: Bool {
        fields.count < Self.fieldLimit
    }

    /// Where a new field goes: after the last field's lines, so comments closing the front matter stay last.
    private var insertionLine: Int {
        fields.last?.lines.upperBound ?? lines.count - 1
    }

    /// A new field's lines, or nil when the field can't be added.
    private func newFieldLines(name: String, value: String) -> [String]? {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard hasRoom, !name.isEmpty, !name.contains(where: \.isNewline), !fields.contains(where: { $0.key == name }) else {
            return nil
        }
        guard Self.isTagsKey(name) else {
            let key = Self.writtenKey(name) + ":"
            if value.contains("\n"), let block = Self.literalLines(value, indent: "  ") {
                return [key + " |"] + block
            }
            return [key + (value.isEmpty ? "" : " " + YAMLScalar.encode(value, style: .plain))]
        }
        let tags = Self.bareTags(value.split(whereSeparator: \.isNewline).joined(separator: " "))
        guard !tags.isEmpty, !fields.contains(where: { Self.isTagsKey($0.key) }) else {
            return nil
        }
        return [Self.writtenKey(name) + ": " + Self.flowList(tags)]
    }

    /// `lines` with `tag` added, or nil when it can't be: a `tags` field the header can't edit gets no second beside it.
    private func adding(_ tag: String, to lines: [String]) -> [String]? {
        guard !tag.isEmpty, !tag.contains(where: \.isNewline), !tags.contains(where: { Self.tagKey($0) == Self.tagKey(tag) }) else {
            return nil
        }
        var lines = lines
        guard let field = tagField else {
            guard hasRoom, !fields.contains(where: { Self.isTagsKey($0.key) }) else {
                return nil
            }
            lines.insert("tags: " + Self.flowList([tag]), at: insertionLine)
            return lines
        }
        switch field.layout {
        case .flowTags(let inline, let items, let separator, let padding):
            let written = items.map(\.place) + [YAMLScalar.encode(tag, style: .plain, inFlow: true)]
            lines[field.lines.lowerBound] = Self.keyLine(inline, value: "[" + padding + written.joined(separator: separator) + padding + "]")
        case .bareTags(let inline, let separator):
            if separator.hasPrefix(","), !tag.contains(",") {
                let joined = (tags + [tag]).joined(separator: separator)
                lines[field.lines.lowerBound] = Self.keyLine(inline, value: YAMLScalar.encode(joined, style: inline.style))
            } else {
                // Without a comma, nothing says which separator the file's tools read: a list reads alike everywhere.
                lines[field.lines.lowerBound] = Self.keyLine(inline, value: Self.flowList(tags + [tag]))
            }
        case .blockTags(let items, let prefix):
            lines.insert(prefix + YAMLScalar.encode(tag, style: .plain), at: (items.last?.place ?? field.lines.lowerBound) + 1)
        case .scalar, .literal, .fixed:
            return nil
        }
        return lines
    }

    /// The tag field without the tags `key` names: gone when no readable tag is left, otherwise each other list item as
    /// written.
    private func removing(_ key: String, from field: Field, in lines: [String]) -> [String] {
        var lines = lines
        let keeps = { (tag: String?) in tag.map { Self.tagKey($0) != key } ?? true }
        switch field.layout {
        case .flowTags(let inline, let items, let separator, let padding):
            let kept = items.filter { keeps($0.tag) }
            guard kept.contains(where: { $0.tag != nil }) else {
                lines.removeSubrange(field.lines)
                return lines
            }
            let list = "[" + padding + kept.map(\.place).joined(separator: separator) + padding + "]"
            lines[field.lines.lowerBound] = Self.keyLine(inline, value: list)
        case .bareTags(let inline, let separator):
            let kept = tags.filter(keeps)
            guard !kept.isEmpty else {
                lines.removeSubrange(field.lines)
                return lines
            }
            if kept.count == 1, kept[0].contains(where: \.isWhitespace) {
                // Alone and without a comma, a tag holding a space would read as several.
                lines[field.lines.lowerBound] = Self.keyLine(inline, value: Self.flowList(kept))
            } else {
                lines[field.lines.lowerBound] = Self.keyLine(inline, value: YAMLScalar.encode(kept.joined(separator: separator), style: inline.style))
            }
        case .blockTags(let items, _):
            guard items.contains(where: { $0.tag != nil && keeps($0.tag) }) else {
                lines.removeSubrange(field.lines)
                return lines
            }
            for item in items.reversed() where !keeps(item.tag) {
                lines.remove(at: item.place)
            }
        case .scalar, .literal, .fixed:
            break
        }
        return lines
    }

    /// `field`'s lines holding `value`, written in kind; nil for a field the header doesn't edit.
    private static func lines(of field: Field, holding value: String, in lines: [String]) -> [String]? {
        switch field.layout {
        case .scalar(let inline):
            // Indented comments under the key stay; a block written above them would take them for its text.
            let comments = lines[field.lines.dropFirst()]
            if value.contains("\n"), inline.style != .double, comments.isEmpty, let block = literalLines(value, indent: "  ") {
                return [keyLine(inline, value: "|")] + block
            }
            let style = inline.raw.isEmpty ? YAMLScalar.Style.plain : inline.style
            return [keyLine(inline, value: value.isEmpty ? "" : YAMLScalar.encode(value, style: style))] + comments
        case .literal(let inline, let indent):
            if value.isEmpty {
                return [keyLine(inline, value: "")]
            }
            guard let block = literalLines(value, indent: indent) else {
                return [keyLine(inline, value: YAMLScalar.encode(value, style: .double))]
            }
            return [keyLine(inline, value: inline.raw)] + block
        case .flowTags, .blockTags, .bareTags, .fixed:
            return nil
        }
    }

    /// `value` as a literal block's lines at `indent`, or nil for text that wouldn't read back as itself: a first non-empty
    /// line starting with whitespace needs an indentation indicator, a last line of only whitespace falls outside the field,
    /// and a block takes no control characters but tabs.
    private static func literalLines(_ value: String, indent: String) -> [String]? {
        let lines = value.split(separator: "\n", omittingEmptySubsequences: false)
        let isEscaped = { (scalar: Unicode.Scalar) in scalar != "\n" && scalar != "\t" && YAMLScalar.isBreakOrControl(scalar) }
        guard let first = lines.first(where: { !$0.isEmpty })?.first, !first.isWhitespace, let last = lines.last,
              !last.allSatisfy(\.isWhitespace), !value.unicodeScalars.contains(where: isEscaped) else {
            return nil
        }
        return lines.map { $0.isEmpty ? "" : indent + $0 }
    }

    /// Lines no field reads, which YAML would read as a block's text above them, or fail on a tab.
    private static func blankSpaces(in lines: inout [String], from start: Int) {
        var index = start
        while index < lines.count, lines[index].allSatisfy({ $0 == " " || $0 == "\t" }) {
            lines[index] = ""
            index += 1
        }
    }

    private static func keyLine(_ inline: Inline, value: String) -> String {
        var head = inline.head
        if value.isEmpty, inline.tail.isEmpty {
            while let last = head.last, last == " " || last == "\t" {
                head.removeLast()
            }
            return head
        }
        if !value.isEmpty, head.hasSuffix(":") {
            head += " "
        }
        let tail = inline.tail
        let separated = tail.isEmpty || tail.first == " " || tail.first == "\t" ? tail : " " + tail
        return head + value + separated
    }

    private static func flowList(_ tags: [String]) -> String {
        "[" + tags.map { YAMLScalar.encode($0, style: .plain, inFlow: true) }.joined(separator: ", ") + "]"
    }

    /// A new field's key, quoted when it wouldn't read back as written.
    private static func writtenKey(_ name: String) -> String {
        YAMLScalar.isPlainSafe(name, inFlow: false) && !name.contains(":") ? name : YAMLScalar.encode(name, style: .double)
    }
}
