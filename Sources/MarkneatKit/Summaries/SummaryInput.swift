import Foundation

/// What the sidebar says about a Markdown file, from no more than its first `readLimit` bytes.
struct SummaryInput: Sendable, Equatable {
    /// Quick Look's preview limit: the whole of nearly every note.
    static let readLimit = PreviewPage.sourceLimit
    /// The longest excerpt, in characters; the row shows one line of it.
    static let excerptLength = 200

    /// The first paragraph's opening sentence, else the first heading that says more than the file's name.
    let excerpt: String?
    /// What the model reads (`SummaryInput+Model.swift`), `nil` when the excerpt already says it all.
    let modelText: String?
    /// Names `modelText`, so a copy, a rename, or an edit the outline leaves alone never runs the model again.
    let digest: String?
    /// `none` for a file read only in part, whose count could be short. Left out of `digest`: a checked box never runs
    /// the model again.
    let tasks: TaskProgress

    init(excerpt: String?, modelText: String? = nil, tasks: TaskProgress = .none) {
        self.excerpt = excerpt
        self.modelText = modelText
        self.tasks = tasks
        digest = modelText.map(Self.digest(of:))
    }

    /// `document` read from a file named `name` (without its extension), `isCut` when the file goes on past it, with
    /// `budget` characters for the model.
    init(document: MarkdownDocument, isCut: Bool, name: String, budget: Int = 0) {
        // Cut inside front matter, the YAML would read as the document's first paragraph.
        guard !(isCut && FrontMatterScanner.opens(document.source) && FrontMatterScanner.scan(document.source) == nil) else {
            self.init(excerpt: nil)
            return
        }
        // The cut can land inside the last block, which a giant paragraph or an inline image's data may be; a blank line
        // before it has ended that block.
        let end = isCut && !Self.endsInBlankLine(document.source.bytes) ? max(document.leaves.count - 1, 0) : document.leaves.count
        self.init(
            excerpt: Self.excerpt(of: document, upTo: end, name: name),
            modelText: Self.modelText(of: document, upTo: end, budget: budget),
            tasks: isCut ? .none : TaskProgress(counting: document)
        )
    }

    private static func excerpt(of document: MarkdownDocument, upTo end: Int, name: String) -> String? {
        var heading: String?
        for index in 0..<end {
            switch document.leaves[index].kind {
            case .paragraph:
                if let sentence = firstSentence(of: text(of: document.content(at: index), name: name), name: name) {
                    return sentence
                }
            case .heading where heading == nil:
                let text = collapsed(document.displayText(at: index))
                if !text.isEmpty, !isName(text, name) {
                    heading = capped(text)
                }
            default:
                continue
            }
        }
        return heading
    }

    private static func endsInBlankLine(_ bytes: some BidirectionalCollection<UInt8>) -> Bool {
        let tail = bytes.reversed().prefix { $0 == 10 || $0 == 13 || $0 == 32 || $0 == 9 }
        return tail.count(where: { $0 == 10 }) >= 2
    }

    /// A paragraph's text, without a first line that only repeats the file's name.
    private static func text(of content: LeafContent, name: String) -> String {
        let text = PlainTextProjection.wordText(of: content)
        let firstLine = AutoNamer.firstLine(of: content)
        guard isName(collapsed(firstLine), name) else {
            return collapsed(text)
        }
        // `wordText` blanks raw HTML to as many spaces, so the first line's length still holds.
        return collapsed(String(decoding: text.utf16.dropFirst(firstLine.utf16.count), as: UTF16.self))
    }

    /// `text` with every run of whitespace or control characters made one space, and an inline image's or footnote
    /// marker's U+FFFC dropped.
    static func collapsed(_ text: String) -> String {
        var result = ""
        var pendingSpace = false
        for scalar in text.unicodeScalars where scalar != "\u{FFFC}" {
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control {
                pendingSpace = !result.isEmpty
                continue
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    /// The first sentence of `text` that the file's name doesn't already show, as the name's leading sentences do when
    /// it was cut from a long first line.
    static func firstSentence(of text: String, name: String) -> String? {
        var sentence: String?
        var pending = ""
        var shown = name[...]
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { substring, range, _, stop in
            pending += substring ?? ""
            let atEnd = range.upperBound == text.endIndex
            // ICU keeps an opening bracket or quote after a sentence's end with that sentence: `。「`, `![[`.
            let split = atEnd ? pending.endIndex : pending.lastIndex { !isOpening($0) }.map(pending.index(after:)) ?? pending.startIndex
            let next = pending[split...].first ?? (atEnd ? nil : text[range.upperBound])
            guard atEnd || endsSentence(pending[..<split], before: next) else {
                return
            }
            let candidate = pending[..<split].trimmingCharacters(in: .whitespaces)
            pending = String(pending[split...])
            guard !candidate.isEmpty else {
                return
            }
            if let rest = remainder(of: shown, after: candidate) {
                shown = rest
            } else {
                sentence = candidate
                stop = true
            }
        }
        return sentence.map(capped)
    }

    /// Whether ICU's break after `piece`, before `next`, ends a sentence: ICU also breaks at a `!` or `?` inside a word
    /// (`[!NOTE]`, a URL's query), which only a space or wide text after it confirms. `。` needs no space after it.
    static func endsSentence(_ piece: Substring, before next: Character?) -> Bool {
        if piece.last?.isWhitespace == true {
            return true
        }
        guard let last = piece.last(where: { !isClosing($0) }) else {
            return false
        }
        if !last.isASCII {
            return last.unicodeScalars.first?.properties.isSentenceTerminal == true
        }
        return (last == "!" || last == "?") && next?.isASCII == false
    }

    private static func isOpening(_ character: Character) -> Bool {
        [.openPunctuation, .initialPunctuation].contains(character.unicodeScalars.first?.properties.generalCategory)
    }

    private static func isClosing(_ character: Character) -> Bool {
        character == "\"" || character == "'"
            || [.closePunctuation, .finalPunctuation].contains(character.unicodeScalars.first?.properties.generalCategory)
    }

    static func capped(_ text: String) -> String {
        text.count > excerptLength ? String(text.prefix(excerptLength - 1)).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    /// Whether `line` only repeats the file's name, as ⌘N names a file after its first line (`AutoNamer`), numbered
    /// beside a file of the same name. A line longer than a name holds isn't all in it.
    private static func isName(_ line: String, _ name: String) -> Bool {
        let stem = AutoNamer.sanitizedStem(line)
        let folded = { (text: String) in text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        return folded(line) == folded(name)
            || line.count <= AutoNamer.maximumLength && line.utf8.count <= AutoNamer.maximumBytes
            && FileNames.isVariant(folded(name), of: folded(stem))
    }

    /// What of `shown`, the part of the file's name not yet matched, follows `sentence`, when it opens with as much of
    /// `sentence` as a name holds, up to a word's end; `nil` when it doesn't.
    private static func remainder(of shown: Substring, after sentence: String) -> Substring? {
        let shown = shown.drop { $0.isWhitespace }
        let options: String.CompareOptions = [.anchored, .caseInsensitive, .diacriticInsensitive]
        guard !shown.isEmpty, let range = shown.range(of: AutoNamer.sanitizedStem(sentence), options: options) else {
            return nil
        }
        let end = sentence.last { !isClosing($0) }?.unicodeScalars.first
        guard range.upperBound == shown.endIndex || shown[range.upperBound].isWhitespace || end?.properties.isSentenceTerminal == true else {
            return nil
        }
        return shown[range.upperBound...]
    }
}
