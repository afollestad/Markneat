import Foundation

/// Code that, written as it was, would run into a block beside it: blank lines don't part indented code from indented
/// code, a footnote takes in indented code under it, and an open fence takes in what follows in its container (blank
/// lines too, in a list item).
extension Writer {
    /// `lines`, with `closingFence` on a line of its own after them.
    func closing(_ lines: [Line], with closingFence: [UInt8]?) -> [Line] {
        guard let closingFence, let last = lines.indices.last else {
            return lines
        }
        var lines = lines
        if lines[last].ending.isEmpty {
            lines[last].ending = lineEnding
        }
        return lines + [Line(text: closingFence, ending: [], prefix: nil)]
    }

    /// Whether `leaf`, the document's leaf at `index`, is written fenced: indented code right after indented code in its
    /// containers (a copy, or an emptied paragraph between them), which blank lines don't part from it, right after a
    /// definition leaf that would take it in (`followsFootnote`), or right before indented code
    /// (`precedesIndentedCode`). Otherwise the closing fence it's copied with (`closingFence(for:in:before:)`), none
    /// when what followed it in the file still does, in its place. The common cases are settled here: calling a check
    /// below copies the writer (a non-mutating method on a large struct), which every code block of a large file would.
    mutating func codeRunOn(_ leaf: Leaf, containers: ContainerPath, at index: Int) -> (writesFenced: Bool, closingFence: [UInt8]?) {
        switch leaf.kind {
        case .code(.indented):
            if case .code(.indented)? = previousText?.kind, let before = previousText?.containers, Self.isSameContainer(before, containers) {
                return (true, nil)
            }
            if case .raw(let reason)? = previousText?.kind, reason == .footnoteDefinition || reason == .referenceDefinition,
               followsFootnote(leaf, in: containers, at: index) {
                return (true, nil)
            }
            return (!Self.keepsItsBytes(leaf, in: containers) && precedesIndentedCode(containers, at: index, before: upcoming.peek()), nil)
        case .code(.fenced):
            let end: Int
            switch leaf.body {
            case .source(let range) where containers === leaf.containers:
                end = range.upperBound
            case .source(let range) where Self.isSameContainer(leaf.containers, containers):
                end = range.upperBound
            case let .moved(range, prefixedFor) where Self.isSameContainer(prefixedFor, containers):
                end = range.upperBound
            case .edited:
                return (false, nil)
            default:
                return (false, closingFence(for: leaf, in: containers, before: upcoming.peek()))
            }
            // Its neighbor in the file, untouched, writes its separator as it was (an edited one's is rewritten: a marker
            // line can become a blank one), so what follows reads as it did: settled here, without the checks.
            // Renumbering moves nothing: only a container's identity says where code is.
            let keepsNeighbor = upcoming.withNext { next in
                guard case .source = next.body, case .source(let trivia) = next.trivia else {
                    return false
                }
                return trivia.lowerBound == end
            } == true
            return (false, keepsNeighbor ? nil : closingFence(for: leaf, in: containers, before: upcoming.peek()))
        default:
            return (false, nil)
        }
    }

    /// Whether `code`, indented, the document's leaf at `index`, written next in `containers`, could read as more of the
    /// definition leaf written last (`previousText`): a footnote's, which takes in indented code after it
    /// (`BlockWalker+Footnotes.swift`), in the same containers, with nothing written since but lines that carry a note
    /// on; or one an edit left reading as blocks ending in indented code (`blockKinds(ofDefinition:content:references:)`), which
    /// runs on into it. Not when both are as the file had them, one right after the other: the parse read them apart,
    /// which a note's text can make it do whatever the lines between say (one opening with a lazy line, which it never
    /// takes, though once edited the code after it is written fenced).
    private func followsFootnote(_ code: Leaf, in containers: ContainerPath, at index: Int) -> Bool {
        guard let note = previousText, Self.isSameContainer(note.containers, containers), case .source(let body) = note.body else {
            return false
        }
        if index > 0, case .source(let codeTrivia) = code.trivia, Self.keepsItsBytes(code, in: containers),
           case let read = document.leaves[index - 1], read.id == note.id, case .source(let noteLines) = read.body,
           noteLines.upperBound == codeTrivia.lowerBound {
            return false
        }
        guard let noteIndex = (0..<index).reversed().first(where: { document.leaves[$0].id == note.id }) else {
            return false
        }
        let content = LeafContentReader.content(of: document.leaves[noteIndex], in: document)
        if MarkdownDocument.blockKinds(ofDefinition: note.kind, content: content, references: document.references)?.last == .code(.indented) {
            return true
        }
        // A link's definition leaf takes nothing in, though it holds a note (`BlockWalker+Footnotes.swift`); one opening no
        // definition by cmark's labels (`[^a b]:`) takes nothing in; the leaf's last does (`[^2]` after `[^a b]: A.`).
        guard note.kind == .raw(.footnoteDefinition), FootnoteReader.lastLabel(in: Array(content.asText.utf8)[...]) != nil else {
            return false
        }
        var start = body.upperBound
        // The line ending put after a last line written without one (`write(_:at:)`) ends the note's line.
        if start > body.lowerBound, output[start - 1] != 10, output[start - 1] != 13, start < output.count {
            start += output[start] == 13 && start + 1 < output.count && output[start + 1] == 10 ? 2 : 1
        }
        let written = SourceBuffer(bytes: Array(output[start...]))
        return (0..<written.lineCount).allSatisfy { BlockWalker.continuesFootnote(written.lineRange($0), in: written, containers: containers) }
    }

    /// Whether indented code an edit changed, the document's leaf at `index`, written in `containers`, which `next`
    /// follows, comes right before indented code still written as the file had it, in its containers: it's written
    /// fenced instead, which keeps the other's bytes (`codeRunOn` then finds fenced code before that). Blank blocks
    /// between them run them together, but not one opening a container: its marker line (a bare `>`) parts them.
    private func precedesIndentedCode(_ containers: ContainerPath, at index: Int, before next: Leaf?) -> Bool {
        var (following, position) = (next, index + 1)
        while let blank = following, document.writesBlankLines(blank),
              ContainerPrefixes.sharedDepth(containers, blank.containers) >= blank.containers.depth {
            position += 1
            following = position < document.leaves.count ? document.leaves[position] : nil
        }
        guard let following, case .code(.indented) = following.kind, Self.keepsItsBytes(following, in: following.containers) else {
            return false
        }
        return Self.isSameContainer(following.containers, containers)
    }

    /// Whether `leaf`, written in `containers`, keeps the bytes the file had: untouched, or moved under the same prefixes.
    private static func keepsItsBytes(_ leaf: Leaf, in containers: ContainerPath) -> Bool {
        switch leaf.body {
        case .source:
            leaf.containers == containers
        case .moved(_, let prefixedFor):
            prefixedFor == containers
        case .edited:
            false
        }
    }

    /// Whether leaves in `lhs` and `rhs` sit in the same container, with nothing opening or closing between them.
    private static func isSameContainer(_ lhs: ContainerPath, _ rhs: ContainerPath) -> Bool {
        lhs === rhs || ContainerPrefixes.sharedDepth(lhs, rhs) == max(lhs.depth, rhs.depth)
    }

    /// The closing fence for `leaf`, written in `containers`, when it's fenced code written without one (it ran on to
    /// its container's end) and what follows now could run into it: `next` in its containers, blank lines after it in
    /// a list item (an item's open fence takes them in), or blank lines at the file's end (the epilogue, past the last
    /// block's own line ending). Its own lines stay as they were, info string and all.
    private func closingFence(for leaf: Leaf, in containers: ContainerPath, before next: Leaf?) -> [UInt8]? {
        guard case .code(.fenced(let character, let length, _)) = leaf.kind, let (range, prefixedFor) = Self.copiedLines(of: leaf) else {
            return nil
        }
        guard runsInto(leaf, in: containers, before: next) else {
            return nil
        }
        let closes = ContentExtractor(source: document.source).closesFence(range, containers: prefixedFor, fence: (character, length))
        return closes ? nil : Array(repeating: character, count: length)
    }

    /// The range of `leaf`'s lines as the file has them, and the containers they were written for; `nil` once edited.
    private static func copiedLines(of leaf: Leaf) -> (range: Range<Int>, prefixedFor: ContainerPath)? {
        switch leaf.body {
        case .source(let range):
            (range, leaf.containers)
        case let .moved(range, prefixedFor):
            (range, prefixedFor)
        case .edited:
            nil
        }
    }

    /// Whether what follows `code`, written in `containers`, could run into it if it were left open.
    private func runsInto(_ code: Leaf, in containers: ContainerPath, before next: Leaf?) -> Bool {
        guard let next else {
            // Blank lines at the file's end (spaces on a last line among them), kept from a block since deleted: they
            // end any quote the code is in, and run into it anywhere else. (An open fence elsewhere took in the file's
            // own; an end holding a quote's `>` lines is written afresh once the last block changes,
            // `MarkdownDocument.documentEndChanged`.)
            return !document.bytes(of: document.epilogue).isEmpty && !Self.isQuoted(containers)
        }
        let shared = ContainerPrefixes.sharedDepth(containers, next.containers)
        // A block written as blank lines is blank lines too, wherever it sits (emptied in place, or left by Return
        // twice); one opening a container writes its marker instead, which ends the code's item.
        if document.writesBlankLines(next), next.containers.depth <= shared {
            return containers.frames.dropFirst(shared).allSatisfy(Self.isItem)
        }
        let inside = shared == containers.depth
        guard !inside else {
            return true
        }
        // The blank lines between them carry only the containers both share: one leaving a quote the code is in ends it,
        // closing the fence, while items go on through them. So only items between them let blank lines in, and only a
        // separator without any spares it: one kept from the file holds blank lines alone (a block's lines take their
        // own line endings) but for the marker of an item opening on a line of its own at its end (`writeTrivia`),
        // which ends the code's item; and the one `TriviaPolicy` picks, when it picks none.
        guard containers.frames.dropFirst(shared).allSatisfy(Self.isItem) else {
            return false
        }
        guard case .automatic = next.trivia else {
            var lines = Self.lines(of: document.bytes(of: next.trivia)[...])
            if let last = lines.last, LineClassifier.isMarkerOnly(last.text[...]), next.containers.depth > shared,
               case .listItem(let item) = next.containers.frames[shared], item.opensOnOwnLine {
                lines.removeLast()
            }
            return !lines.isEmpty
        }
        let previous = TriviaPolicy.Previous(leaf: code, containers: containers, runsToBlankLine: false)
        return !TriviaPolicy.separator(after: previous, before: next, containers: next.containers, lineEnding: lineEnding).isEmpty
    }
}

extension LeafKind {
    var isCode: Bool {
        if case .code = self {
            return true
        }
        return false
    }
}
