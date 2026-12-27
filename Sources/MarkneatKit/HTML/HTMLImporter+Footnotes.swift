import Foundation

/// Footnotes in pasted HTML, as cmark-gfm (GitHub's pages, Markneat's own), pandoc, markdown-it, kramdown, goldmark
/// and Python-Markdown write them: a numbered list of notes after the text, and a small raised number wherever one is
/// named. Found before the text is read, since a number only reads as a marker where its note came along: one copied
/// without it stays the link or text it was.
///
/// A note's label is its place among the notes. Its references are the links that lead to it (`href="#fn-1"` to
/// `<li id="fn-1">`), however a renderer marks them, or, with no link (a copy of Markneat's), the raised numbers
/// showing its number.
struct HTMLFootnotes {
    /// Each reference's label, by the token that opens it.
    private(set) var references: [Int: String] = [:]
    /// Each note's label and the tokens inside its item, in the list's order.
    private(set) var notes: [(label: String, tokens: Range<Int>)] = []
    /// Tokens the walk leaves out, by where each run starts, as the token after it.
    private(set) var skipped: [Int: Int] = [:]

    init(_ tokens: [HTMLTokenizer.Token]) {
        var labels: [String: String] = [:]
        var index = 0
        while index < tokens.count {
            guard let list = Self.noteList(in: tokens, at: index) else {
                index += 1
                continue
            }
            for item in Self.items(of: list.items, in: tokens) {
                let label = String(notes.count + 1)
                notes.append((label, item.tokens))
                if let id = item.id {
                    labels[id] = label
                }
            }
            skipped[index] = list.end
            index = list.end
        }
        guard !notes.isEmpty else {
            return
        }
        let shown = Set(notes.map(\.label))
        index = 0
        while index < tokens.count {
            guard case .tag(let tag) = tokens[index], !tag.isClosing else {
                index += 1
                continue
            }
            var label: String?
            if tag.name == "a" {
                label = Self.address(of: tag).flatMap { labels[String($0)] }
            } else if tag.name == "sup", Self.classes(of: tag).contains("footnote-ref") {
                label = Self.label(ofNumber: index, in: tokens, addresses: labels, shown: shown)
            }
            guard label != nil || Self.isBacklink(tag) || tag.name == "hr" && Self.classes(of: tag).contains("footnotes-sep") else {
                index += 1
                continue
            }
            let end = Self.end(of: index, in: tokens)
            references[index] = label
            skipped[index] = end
            index = end
        }
    }

    /// The note list `tokens[index]` opens, if it does, as the tokens inside the list and the token after all that
    /// holds it: the element that holds the notes (`class="footnotes"`) with a list in it, or a list whose first item
    /// is a note's (`<li id="fn1">`), copied alone or in Python-Markdown's `class="footnote"`. Sphinx and Substack give
    /// that class to each note, whose own list is no notes.
    private static func noteList(in tokens: [HTMLTokenizer.Token], at index: Int) -> (items: Range<Int>, end: Int)? {
        guard case .tag(let tag) = tokens[index], !tag.isClosing else {
            return nil
        }
        var list = index
        let classes = classes(of: tag)
        let holdsNotes = classes.contains("footnotes")
        if tag.name == "ol" {
            guard holdsNotes || startsWithNote(tokens[(index + 1)...]) else {
                return nil
            }
        } else if holdsNotes || classes.contains("footnote") {
            guard let inner = (index + 1..<end(of: index, in: tokens)).first(where: { opens("ol", tokens[$0]) }),
                  holdsNotes || startsWithNote(tokens[(inner + 1)...]) else {
                return nil
            }
            list = inner
        } else {
            return nil
        }
        return ((list + 1)..<max(list + 1, end(of: list, in: tokens) - 1), end(of: index, in: tokens))
    }

    /// The items of a list whose own tokens are `range`: each one's `id` and the tokens inside it. An item ends where
    /// the next starts, as HTML lets one.
    private static func items(of range: Range<Int>, in tokens: [HTMLTokenizer.Token]) -> [(id: String?, tokens: Range<Int>)] {
        var items: [(id: String?, tokens: Range<Int>)] = []
        var open: (id: String?, start: Int)?
        var depth = 0
        for index in range {
            guard case .tag(let tag) = tokens[index] else {
                continue
            }
            if tag.name == "ol" || tag.name == "ul" {
                depth += tag.isClosing ? -1 : 1
            } else if tag.name == "li", depth == 0 {
                if let item = open {
                    items.append((item.id, item.start..<index))
                }
                open = tag.isClosing ? nil : (tag.value(of: "id"), index + 1)
            }
        }
        if let item = open {
            items.append((item.id, item.start..<range.upperBound))
        }
        return items
    }

    /// The label of the raised number `tokens[index]` opens: its note's, by the link in it when it has one, or else by
    /// the number it shows; `nil` when the copy holds no such note.
    private static func label(ofNumber index: Int, in tokens: [HTMLTokenizer.Token], addresses: [String: String], shown: Set<String>) -> String? {
        var text = ""
        for token in tokens[index..<end(of: index, in: tokens)] {
            switch token {
            case .text(let part):
                text += part
            case .tag(let tag):
                if let address = address(of: tag) {
                    return addresses[String(address)]
                }
            }
        }
        let number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return shown.contains(number) ? number : nil
    }

    /// Where on its page `tag` links to: what follows the `#`, which a browser's copy writes after the page's own
    /// address.
    private static func address(of tag: HTMLTag) -> Substring? {
        guard let href = tag.value(of: "href"), let hash = href.lastIndex(of: "#") else {
            return nil
        }
        return href[href.index(after: hash)...]
    }

    /// Whether `tag` is a note's link back to where it's named: marked so, or addressed `fnref…`, which is all some
    /// renderers (rustdoc, LessWrong) tell it by.
    private static func isBacklink(_ tag: HTMLTag) -> Bool {
        guard tag.name == "a" else {
            return false
        }
        let classes = classes(of: tag)
        return has("data-footnote-backref", tag) || classes.contains("footnote-backref") || classes.contains("footnote-back")
            || address(of: tag)?.hasPrefix("fnref") ?? false
    }

    /// Whether the first tag in `tokens`, a list's, opens a note's item, told by its `id`: `fn-1` (Markneat), `fn1`
    /// (pandoc, markdown-it), `fn:1` (kramdown, goldmark, Python-Markdown), `user-content-fn-1-…` (GitHub).
    private static func startsWithNote(_ tokens: ArraySlice<HTMLTokenizer.Token>) -> Bool {
        guard case .tag(let item) = tokens.first(where: { if case .tag = $0 { true } else { false } }), item.name == "li", !item.isClosing,
              let id = item.value(of: "id") else {
            return false
        }
        let name = id.hasPrefix("user-content-") ? id.dropFirst("user-content-".count) : id[...]
        // Then a number or a separator: not a word that only starts so.
        return name.hasPrefix("fn") && name.dropFirst(2).first.map { $0.isNumber || $0 == "-" || $0 == ":" } ?? false
    }

    /// A note labelled `label` holding `blocks`, as the definition Markdown writes it: its first block after the
    /// opening, the rest indented under it, which `FootnoteDefinition.text` reads back.
    static func definition(_ label: String, _ blocks: MarkdownDocument) -> String {
        var written = String(utf8: MarkdownSerializer.serialize(blocks, verifyingContext: false, settlingBareLinks: false).bytes)[...]
        // A no-break space too: kramdown, goldmark and Python-Markdown part a note from its link back with one.
        while written.last?.isWhitespace == true {
            written = written.dropLast()
        }
        var lines = written.split(separator: "\n", omittingEmptySubsequences: false)[...]
        while lines.first?.isEmpty == true {
            lines = lines.dropFirst()
        }
        var text = "[^\(label)]:"
        for (index, line) in lines.enumerated() {
            text += index == 0 ? " " + line : "\n" + (line.isEmpty ? "" : "    " + line)
        }
        return text
    }

    private static func classes(of tag: HTMLTag) -> [Substring] {
        (tag.value(of: "class") ?? "").split(whereSeparator: \.isWhitespace)
    }

    /// Whether `tag` has `attribute`, with a value or without (`data-footnote-backref`, `data-footnote-backref=""`).
    private static func has(_ attribute: String, _ tag: HTMLTag) -> Bool {
        tag.attributes.contains { $0.name.caseInsensitiveCompare(attribute) == .orderedSame }
    }

    private static func opens(_ name: String, _ token: HTMLTokenizer.Token) -> Bool {
        if case .tag(let tag) = token {
            return tag.name == name && !tag.isClosing
        }
        return false
    }

    /// The token after the element `tokens[index]` opens: past its closing tag, counting the same element nested in it,
    /// or the tag itself where it has none to wait for; everything after it where it's never closed.
    private static func end(of index: Int, in tokens: [HTMLTokenizer.Token]) -> Int {
        guard case .tag(let opening) = tokens[index], !opening.isSelfClosing, opening.name != "hr" else {
            return index + 1
        }
        var depth = 0
        for next in index..<tokens.count {
            guard case .tag(let tag) = tokens[next], tag.name == opening.name, !tag.isSelfClosing else {
                continue
            }
            depth += tag.isClosing ? -1 : 1
            if depth == 0 {
                return next + 1
            }
        }
        return tokens.count
    }
}

extension HTMLBlockBuilder {
    mutating func read(_ tokens: [HTMLTokenizer.Token], in range: Range<Int>, footnotes: HTMLFootnotes) {
        var index = range.lowerBound
        while index < range.upperBound {
            if let label = footnotes.references[index] {
                footnoteReference(label)
            }
            if let end = footnotes.skipped[index] {
                index = end
                continue
            }
            if preDepth == 0, HTMLTokenizer.Token.isConvertedSpace(tokens[index..<min(index + 3, range.upperBound)]) {
                text(" ")
                index += 3
                continue
            }
            switch tokens[index] {
            case .text(let text):
                self.text(text)
            case .tag(let tag):
                if tag.isClosing {
                    close(tag.name)
                } else {
                    open(tag)
                }
            }
            index += 1
        }
    }

    /// A footnote's marker in the text being read. Code shows no marker, and a table takes text only inside a cell.
    private mutating func footnoteReference(_ label: String) {
        guard preDepth == 0, table?.inCell ?? true else {
            return
        }
        inline.appendFootnoteReference(label)
        isStyled = true
    }
}
