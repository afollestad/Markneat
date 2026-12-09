import Foundation

/// What Format ▸ Block Style, the list and quote commands, and the slash menu's block items make a selection's blocks
/// (`MarkdownDocument.apply(_:to:)`).
public enum BlockStyle: Sendable, Hashable {
    case paragraph
    /// An ATX heading of level 1 through 6.
    case heading(Int)
    case codeBlock
    case bulletedList
    case numberedList
    case taskList
    case quote

    /// The command's name, as Undo and the slash menu give it.
    public var title: String {
        switch self {
        case .paragraph: "Paragraph"
        case .heading(let level): "Heading \(level)"
        case .codeBlock: "Code Block"
        case .bulletedList: "Bulleted List"
        case .numberedList: "Numbered List"
        case .taskList: "Task List"
        case .quote: "Quote"
        }
    }

    /// Whether applying the style to blocks that all have it takes it off again.
    var toggles: Bool {
        switch self {
        case .paragraph, .heading:
            false
        case .codeBlock, .bulletedList, .numberedList, .taskList, .quote:
            true
        }
    }
}

/// Block styles over a range of leaves. Each style looks only at the leaves it can apply to (`StyleFit`): a divider,
/// table, or front matter in a selection stays as it is, and neither keeps the style off the rest nor clears its check
/// mark.
extension MarkdownDocument {
    /// Whether every leaf in `range` that `style` applies to already has it (the menu item's check mark).
    public func hasBlockStyle(_ style: BlockStyle, in range: Range<Int>) -> Bool {
        var found = false
        for index in range.clamped(to: leaves.indices) {
            switch fit(style, at: index) {
            case .has:
                found = true
            case .takes:
                return false
            case .ignores:
                continue
            }
        }
        return found
    }

    /// Whether `apply` would change anything (menu validation).
    public func canApply(_ style: BlockStyle, to range: Range<Int>) -> Bool {
        let range = range.clamped(to: leaves.indices)
        if case .heading(let level) = style, !(1...6).contains(level) {
            return false
        }
        if hasBlockStyle(style, in: range) {
            return style.toggles
        }
        guard range.contains(where: { fit(style, at: $0) == .takes }) || (style == .quote && quotesBlankLines(in: range)) else {
            return false
        }
        switch style {
        case .taskList:
            // cmark-gfm finds a task box only on a line that starts with its item's marker, never after a quote's `>`.
            return !range.contains { fit(style, at: $0) != .ignores && isQuoted(at: $0) }
        case .quote:
            // A quote in a task item can start the item's first line, where its box would read as text.
            return !range.contains { inTaskItem(at: $0) }
        default:
            return true
        }
    }

    /// Applies `style` to the leaves in `range` (a toggle for code block, the lists, and quote: when every leaf already
    /// has it, it's taken off). Returns the leaves the styled blocks span afterwards, for the editor to reselect, or nil
    /// when nothing changed.
    @discardableResult
    public mutating func apply(_ style: BlockStyle, to range: Range<Int>) -> Range<Int>? {
        let range = range.clamped(to: leaves.indices)
        guard canApply(style, to: range) else {
            return nil
        }
        let removing = hasBlockStyle(style, in: range)
        switch style {
        case .paragraph:
            for index in range where fit(style, at: index) == .takes {
                makeParagraph(at: index)
            }
        case .heading(let level):
            for index in range where fit(style, at: index) == .takes {
                makeHeading(at: index, level: level)
            }
        case .codeBlock where removing:
            for index in range where fit(style, at: index) == .has {
                makeParagraph(at: index)
            }
        case .codeBlock:
            return makeCodeBlocks(in: range)
        case .bulletedList, .numberedList, .taskList:
            if removing {
                removeListStyle(from: range)
            } else {
                addListStyle(style, to: range)
            }
        case .quote:
            if removing {
                unquote(range)
            } else {
                quote(range)
            }
        }
        return range
    }

    // MARK: Fit

    /// How `style` meets the leaf at `index`.
    func fit(_ style: BlockStyle, at index: Int) -> StyleFit {
        switch style {
        case .paragraph, .heading, .codeBlock:
            Self.kindFit(style, of: leaves[index].kind)
        case .bulletedList, .numberedList, .taskList:
            listFit(style, at: index)
        case .quote:
            quoteFit(at: index)
        }
    }

    /// A text style's fit: paragraphs, headings, code, and empty containers' blocks take one another's kinds, except
    /// that a heading, one line, takes no code block's lines.
    private static func kindFit(_ style: BlockStyle, of kind: LeafKind) -> StyleFit {
        switch (style, kind) {
        case (.paragraph, .paragraph), (.paragraph, .empty), (.codeBlock, .code):
            .has
        case let (.heading(level), .heading(current, _)) where level == current:
            .has
        case (.paragraph, .heading), (.paragraph, .code), (.heading, .paragraph), (.heading, .heading), (.heading, .empty),
             (.codeBlock, .paragraph), (.codeBlock, .heading), (.codeBlock, .empty):
            .takes
        default:
            .ignores
        }
    }

    /// Whether the leaf at `index` is in a quote, at any depth.
    func isQuoted(at index: Int) -> Bool {
        leaves[index].containers.frames.contains { $0.listItem == nil }
    }

    /// Whether the leaf at `index` is in a task item, at any depth.
    func inTaskItem(at index: Int) -> Bool {
        leaves[index].containers.frames.contains { $0.listItem?.task != nil }
    }

    /// The runs of consecutive leaves in `range` that `includes` picks and that share their containers.
    func runs(in range: Range<Int>, where includes: (Int) -> Bool) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int?
        for index in range {
            let included = includes(index)
            if let open = start, !included || leaves[open].containers != leaves[index].containers {
                runs.append(open..<index)
                start = nil
            }
            if start == nil, included {
                start = index
            }
        }
        if let open = start {
            runs.append(open..<range.upperBound)
        }
        return runs
    }

    // MARK: Kinds

    /// Turns the heading or code block at `index` into a paragraph. A code block's lines become hard-broken lines, less
    /// the blank lines at its ends (breaks with nothing on one side, which nobody typed), each read as Markdown: what
    /// Code Block made of a paragraph (`LeafContent.codeText(references:)`) comes back as it was.
    private mutating func makeParagraph(at index: Int) {
        let code: String? = if case .code = leaves[index].kind {
            content(at: index).asText.trimmingCharacters(in: .newlines)
        } else {
            nil
        }
        if let code {
            changeKind(at: index, to: .paragraph, with: .inline(InlineContent(markdownLines: code, references: references)))
        } else {
            changeKind(at: index, to: .paragraph)
        }
        settleOpeningParagraph(at: index)
        settleLists(around: index)
    }

    /// Turns the paragraph, heading, or empty container's block at `index` into an ATX heading (a closed one stays
    /// closed), its soft breaks spaces, as they show: Markdown ends a heading at the end of its line. A hard break
    /// stays, written `<br>`.
    private mutating func makeHeading(at index: Int, level: Int) {
        var closed = false
        if case .heading(_, .atx(let isClosed)) = leaves[index].kind {
            closed = isClosed
        }
        replaceContent(at: index, with: .inline(content(at: index).asInline.onOneLine))
        changeKind(at: index, to: .heading(level: level, style: .atx(closed: closed)))
        settleLists(around: index)
    }

    /// Makes each run of leaves in `range` that share their containers one code block. Returns the range the leaves
    /// span once the runs are merged.
    private mutating func makeCodeBlocks(in range: Range<Int>) -> Range<Int> {
        var removed = 0
        for run in runs(in: range, where: { fit(.codeBlock, at: $0) != .ignores }).reversed() {
            removed += mergeIntoCodeBlock(run)
        }
        return range.lowerBound..<(range.upperBound - removed)
    }

    /// Makes the leaves of `run` one fenced code block of their text, a line or more each, in the first's place: a
    /// backtick fence, or the fence and info string of a fenced code block among them. Returns how many leaves went.
    private mutating func mergeIntoCodeBlock(_ run: Range<Int>) -> Int {
        let first = run.lowerBound
        if run.count == 1, case .code = leaves[first].kind {
            return 0
        }
        let text = run.map { content(at: $0).codeText(references: references) }.joined(separator: "\n")
        var style = CodeStyle.fenced(character: UInt8(ascii: "`"), length: 3, info: "")
        for index in run {
            if case .code(let fenced) = leaves[index].kind, case .fenced = fenced {
                style = fenced
                break
            }
        }
        changeKind(at: first, to: .code(style), with: .text(text))
        removeLeaves((first + 1)..<run.upperBound)
        settleLists(around: first)
        return run.count - 1
    }

    /// A paragraph with no text that opens its innermost container is that container's empty block, as a shortcut typed
    /// into an empty paragraph leaves it.
    mutating func settleOpeningParagraph(at index: Int) {
        guard leaves[index].kind == .paragraph, content(at: index).length == 0, opensInnermostContainer(at: index) else {
            return
        }
        setKind(at: index, .empty)
        replaceContent(at: index, with: .none)
    }
}

/// How a block style meets one leaf.
enum StyleFit {
    /// The leaf already has the style.
    case has
    /// Applying the style changes the leaf.
    case takes
    /// The style doesn't apply to this kind of leaf, which stays as it is.
    case ignores
}

extension InlineContent {
    /// This content on one line, as a heading holds it: each soft break a space. A soft break's text is already the space
    /// it shows, so the text and every other span stay as they are; only the breaks go, with the origins of runs holding
    /// one, whose source has the line break. In one pass: replacing each break in turn copied the whole text per line,
    /// and one key joins a hard-wrapped paragraph of thousands of lines onto a heading.
    var onOneLine: InlineContent {
        let breaks = spans.compactMap { $0.style == .softBreak ? $0.range.lowerBound : nil }.sorted()
        guard !breaks.isEmpty else {
            return self
        }
        var result = self
        result.spans.removeAll { $0.style == .softBreak }
        result.origins.removeAll { origin in
            // The first break at or after the run's start, and whether the run takes it in.
            var (low, high) = (0, breaks.count)
            while low < high {
                let middle = (low + high) / 2
                (low, high) = breaks[middle] < origin.displayRange.lowerBound ? (middle + 1, high) : (low, middle)
            }
            return low < breaks.count && breaks[low] < origin.displayRange.upperBound
        }
        return result
    }
}
