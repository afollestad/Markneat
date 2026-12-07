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
            guard let field = field(id), case .scalar(let inline) = field.layout, case .text(let old) = field.value, old != value,
                  !value.contains(where: \.isNewline) else {
                return nil
            }
            let style = inline.raw.isEmpty ? YAMLScalar.Style.plain : inline.style
            lines[field.lines.lowerBound] = Self.keyLine(inline, value: value.isEmpty ? "" : YAMLScalar.encode(value, style: style))
        case .addField(let name, let value):
            guard let line = newFieldLine(name: name, value: value) else {
                return nil
            }
            lines.insert(line, at: insertionLine)
        case .removeField(let id):
            guard let field = field(id) else {
                return nil
            }
            lines.removeSubrange(field.lines)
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

    /// A new field's line, or nil when the field can't be added.
    private func newFieldLine(name: String, value: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespaces)
        // A line break would make the value text the header can't edit on one line.
        guard hasRoom, !name.isEmpty, !(name + value).contains(where: \.isNewline), !fields.contains(where: { $0.key == name }) else {
            return nil
        }
        guard Self.isTagsKey(name) else {
            return Self.writtenKey(name) + ":" + (value.isEmpty ? "" : " " + YAMLScalar.encode(value, style: .plain))
        }
        let tags = Self.bareTags(value)
        guard !tags.isEmpty, !fields.contains(where: { Self.isTagsKey($0.key) }) else {
            return nil
        }
        return Self.writtenKey(name) + ": " + Self.flowList(tags)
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
        case .scalar, .fixed:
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
        case .scalar, .fixed:
            break
        }
        return lines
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
