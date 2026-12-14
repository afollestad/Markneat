import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Check Document Now (⌘;), Show Spelling and Grammar (⌘:), and the spelling panel's Find Next, over the whole document,
/// where AppKit's own items would check the block with the keyboard alone: the next misspelling a block would mark
/// (`TextBlockView+Spelling.swift`), found in `DocumentText`'s offsets (`SpellingSearch`) and selected in its block
/// (`selectFound`), whose view the panel's Change and Ignore then reach.
extension BlockListView {
    /// Selects the next misspelling from the selection's end, or, `fromStart`, its start (a misspelled word selected is
    /// the panel's to show), and shows it in the spelling panel.
    func checkSpellingInDocument(fromStart: Bool = false) {
        guard isEditable, engine.document != nil else {
            return
        }
        commitMarkedText()
        guard let document = engine.document else {
            return
        }
        let check = spelling.documentCheck
        if check.panelLearnedWord() {
            NotificationCenter.default.post(name: .learnedWordsDidChange, object: self)
            spellingFileDidChange()
        }
        let selected = engine.findSelectedRange(orLastCaret: true)
        let tag = spelling.searchTag()
        if let words = controller?.ignoredWords {
            words.give(toSpellDocumentWithTag: tag)
        } else {
            NSSpellChecker.shared.setIgnoredWords([], inSpellDocumentWithTag: tag)
        }
        let text = DocumentSpellingText(text: DocumentText(document), segmented: Set(engine.segmented.keys)) { [weak self] in
            self?.engine.document?.leaves.isIdentical(to: document.leaves) == true
        }
        let search = SpellingSearch(text: text, tag: tag, grammar: spelling.checksSpelling && spelling.checksGrammar)
        // The keyboard leaving for the find bar or the sidebar is going on too (the spelling panel takes none from it).
        let responder = window?.firstResponder
        check.start(
            search, from: fromStart ? selected.location : NSMaxRange(selected),
            moved: { [weak self, weak responder] in
                self.map { $0.window?.firstResponder !== responder || $0.engine.findSelectedRange(orLastCaret: true) != selected } ?? true
            },
            select: { [weak self] range in
                // Scrolled to where it shows, in its block, as find scrolls to a match.
                self?.engine.selectFound(range)
                self?.engine.revealFound(range)
            }
        )
    }

    /// Show Spelling and Grammar: the spelling panel, and the misspelling selected or the next in it.
    func showSpellingPanel() {
        guard isEditable, engine.document != nil else {
            return
        }
        spelling.documentCheck.panel.show()
        checkSpellingInDocument(fromStart: true)
    }
}

extension BlockListCanvas {
    /// While the canvas has the keyboard (blocks selected, a selection across them), as in a block.
    @objc func checkSpelling(_ sender: Any?) {
        list?.checkSpellingInDocument()
    }

    @objc func showGuessPanel(_ sender: Any?) {
        list?.showSpellingPanel()
    }
}

/// A rendered document as a spelling search reads it: `DocumentText`'s offsets, a run of leaves at a time, with only the
/// blocks the list checks (`TextBlockView+Spelling.swift`) checked, and a misspelling counted as its block would mark it.
struct DocumentSpellingText: SpellingSearchText {
    let text: DocumentText
    /// The paragraphs too long to show whole (`BlockRenderer.paragraphSegmentThreshold`), whose views check nothing.
    let segmented: Set<BlockID>
    /// Whether the list still shows `text`'s document.
    let shows: () -> Bool
    /// The leaf whose text `marks` last read, as a check's results come in order.
    private let read = ReadLeaf()
    /// How long a block of anything else may be to go into a run of prose as spaces rather than ending it: code, a
    /// divider, or an image's HTML between paragraphs, which would otherwise each take a check of its own.
    static let spacedLength = 1_024
    /// How many blocks of anything else one chunk passes over at most, so a file of them gives the main actor turns.
    static let passedOverCount = 4_096

    init(text: DocumentText, segmented: Set<BlockID>, shows: @escaping () -> Bool) {
        self.text = text
        self.segmented = segmented
        self.shows = shows
    }

    var length: Int { text.length }
    var isCurrent: Bool { shows() }

    func unit(containing offset: Int) -> Range<Int> {
        guard let (index, start) = text.leaf(containing: offset) else {
            return length..<length
        }
        return start..<(start + text.document.leaves[index].summary.displayLength + 1)
    }

    func chunk(from offset: Int, length: Int, upTo limit: Int) -> SpellingSearch.Chunk {
        let leaves = text.document.leaves
        var leaf = text.leaf(containing: offset)?.index ?? leaves.count
        var end = offset
        // Blocks the list doesn't check, passed over whole, however long.
        var passed = 0
        while leaf < leaves.count, end < limit, passed < Self.passedOverCount, !isProse(leaf) {
            end += leaves[leaf].summary.displayLength + 1
            leaf += 1
            passed += 1
        }
        guard end == offset else {
            return SpellingSearch.Chunk(start: offset, length: end - offset, text: nil)
        }
        var units: [UInt16] = []
        while leaf < leaves.count, offset + units.count < limit, units.count < length {
            let shown = leaves[leaf].summary.displayLength
            if isProse(leaf) {
                units += proseUnits(ofLeaf: leaf)
            } else if shown <= Self.spacedLength {
                units += repeatElement(0x20, count: shown)
            } else {
                break
            }
            units.append(0x0A)
            leaf += 1
        }
        return SpellingSearch.Chunk(start: offset, length: units.count, text: NSString(characters: units, length: units.count) as String)
    }

    func marks(_ range: NSRange) -> Bool {
        guard let (index, start) = text.leaf(containing: range.location), isProse(index) else {
            return false
        }
        let shown = text.document.leaves[index].summary.displayLength
        guard NSMaxRange(range) <= start + shown else {
            return false
        }
        if read.index != index {
            read.index = index
            read.others = Self.otherRuns(of: text.document.content(at: index)).map {
                NSRange(location: $0.lowerBound, length: $0.count)
            }.sorted { $0.location < $1.location }
            read.cutsWord = nil
        }
        // A leaf the parser measured short of its text is read cut there (`DocumentText.units(ofLeaf:)`): a word's
        // start, which isn't the word its block marks or not.
        if NSMaxRange(range) == start + shown, cutsWord(ofLeaf: index, at: shown) {
            return false
        }
        return SpellingSearch.isClear(NSRange(location: range.location - start, length: range.length), of: read.others)
    }

    /// Whether the leaf's text goes on past `shown`, its measured length, within a word.
    private func cutsWord(ofLeaf index: Int, at shown: Int) -> Bool {
        if let cutsWord = read.cutsWord {
            return cutsWord
        }
        let full = text.document.displayText(at: index) as NSString
        // A surrogate is half of a character that's no space.
        let next = full.length > shown ? UnicodeScalar(full.character(at: shown)) : " "
        let cuts = full.length > shown && !(next.map(CharacterSet.whitespacesAndNewlines.contains) ?? false)
        read.cutsWord = cuts
        return cuts
    }

    /// The blocks the list checks: paragraphs, headings, and a table's rows, shown whole.
    private func isProse(_ index: Int) -> Bool {
        let leaf = text.document.leaves[index]
        if case .tableRow(let row) = leaf.kind {
            return row.role != .delimiter
        }
        return BlockListEngine.isInline(leaf.kind) && !segmented.contains(leaf.id)
    }

    /// The leaf's text, a table row's cells each a paragraph of its own, as its view shows them and the list checks them.
    private func proseUnits(ofLeaf index: Int) -> [UInt16] {
        let units = text.units(ofLeaf: index)
        guard case .tableRow = text.document.leaves[index].kind else {
            return units
        }
        return units.map { $0 == 0x09 ? 0x0A : $0 }
    }

    /// Where a prose leaf's text is code, a link, an image, a footnote marker, or source shown as written, which aren't
    /// checked.
    private static func otherRuns(of content: LeafContent) -> [Range<Int>] {
        switch content {
        case .inline(let inline):
            return otherRuns(of: inline)
        case .cells(let cells):
            var offset = 0
            var runs: [Range<Int>] = []
            for cell in cells {
                runs += otherRuns(of: cell).map { ($0.lowerBound + offset)..<($0.upperBound + offset) }
                offset += cell.length + (PlainTextProjection.cellSeparator as NSString).length
            }
            return runs
        case .text, .none:
            return []
        }
    }

    private static func otherRuns(of inline: InlineContent) -> [Range<Int>] {
        inline.spans.compactMap { span in
            switch span.style {
            case .code, .link, .image, .footnoteReference, .raw:
                span.range
            default:
                nil
            }
        }
    }
}

/// The runs of a leaf `DocumentSpellingText.marks` read last, kept for the results after it in the same leaf.
private final class ReadLeaf {
    var index: Int?
    var others: [NSRange] = []
    var cutsWord: Bool?
}
