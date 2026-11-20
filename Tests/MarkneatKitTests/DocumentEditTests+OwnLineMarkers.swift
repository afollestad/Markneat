import Foundation
import Testing

@testable import MarkneatKit

/// Item markers written on lines of their own before a block: a task item's with its box before anything but its own
/// paragraph, and a plain item's opening on the same line before one.
extension DocumentEditTests {
    /// Task items opening at a block other than their own paragraph, one inside another (a pasted item whose empty first
    /// paragraph went, a copied code block), each get their marker and box on a line of their own, and so does a plain
    /// item opening on the same line before one (a pasted empty item dropped, a copied heading): a box on a line its
    /// item's marker doesn't start reads as text.
    @Test
    func nestedTaskItemsOpeningAtABlockEachGetTheirBoxLine() {
        var pasted = MarkdownParser.parse(SourceBuffer("- [x] b\n  - [ ] c\n    > q\n- [ ] d\n"))
        pasted.paste(pasted.fragment(from: spot(1, 1), to: spot(3, 1)), at: spot(0, 0))
        var copied = MarkdownParser.parse(SourceBuffer("- [x] \n  - [ ] \n    ```\n    c\n    ```\n"))
        copied.duplicate(0..<1)
        var plainFirst = MarkdownParser.parse(SourceBuffer("- [x] a\n  - [ ] b\n    - [x] c\n- [ ] d\n"))
        plainFirst.paste(DocumentFragment(markdown: "-\n"), at: spot(0, 1))
        var plainBetween = MarkdownParser.parse(SourceBuffer("- [ ] \n  - \n    - [x] \n      # h\n"))
        plainBetween.duplicate(0..<1)
        // A wide item's marker moves right, as an empty item's does, so the item keeps its text column.
        var plainWide = MarkdownParser.parse(SourceBuffer("-   [x] a\n    - [ ] b\n\n    more\n"))
        plainWide.paste(DocumentFragment(markdown: "-\n"), at: spot(0, 1))
        for (document, expected) in [
            (pasted, "- [x] \n  - [ ] \n    > q\n- [x] db\n  - [ ] c\n    > q\n- [ ] d\n"),
            (copied, "- [x] \n  - [ ] \n    ```\n    c\n    ```\n- [x] \n  - [ ] \n    ```\n    c\n    ```\n"),
            (plainFirst, "- [x] a\n-\n  - [ ] b\n    - [x] c\n- [ ] d\n"),
            (plainBetween, "- [ ] \n  - \n    - [x] \n      # h\n- [ ] \n  -\n    - [x] \n      # h\n"),
            (plainWide, "-   [x] a\n\n  -\n    - [ ] b\n\n    more\n")
        ] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == expected)
            #expect(!serialized.isReparsed)
            #expect(columns(of: serialized.document) == columns(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
        }
    }

    /// A divider opening an item under a paragraph still open needs no blank line before it: `- ___` has text after its
    /// marker, so it interrupts the paragraph, though the divider's own line is picked only once it's written.
    @Test
    func aDividerOpeningAnItemUnderAParagraphNeedsNoBlankLine() {
        var document = MarkdownParser.parse(SourceBuffer("- p\n  - x\n"))
        document.changeKind(at: 1, to: .thematicBreak)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- p\n  - ___\n")
        #expect(!serialized.isReparsed)
    }

    /// An ordered item numbered past 1 right under a paragraph still open gets a blank line before it, as it can't
    /// interrupt one: here the rest of a list outdented from under its first item.
    @Test
    func anOrderedItemPastOneUnderAParagraphIsKeptApartFromIt() {
        var document = MarkdownParser.parse(SourceBuffer("- p\n  1. a\n  2. b\n  3. c\n"))
        let outdented = document.outdentItem(at: 2)
        #expect(outdented)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- p\n  1. a\n- b\n\n  3. c\n")
        #expect(!serialized.isReparsed)
    }

    /// A marker alone on its line right under a paragraph still open gets a blank line before it: it would underline
    /// the paragraph into a heading (`-`) or continue it (`1.`), as an empty item can't interrupt one.
    @Test(arguments: [
        ("- a\n  - b\n    - [ ] c\n", "- a\n\n  -\n    - [ ] c\n"),
        ("- a\n  1. b\n     - [ ] c\n", "- a\n\n  1.\n     - [ ] c\n")
    ])
    func aMarkerAloneUnderAParagraphIsKeptApartFromIt(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// An item joined into the paragraph of the item it's nested in, whose own blocks start with a nested item, leaves
    /// no marker alone above that: the nested item takes its place.
    @Test(arguments: [
        ("- a\n  - b\n    - [ ] c\n", "- ab\n  - [ ] c\n"),
        ("- a\n  1. b\n     - [ ] c\n", "- ab\n  - [ ] c\n")
    ])
    func anItemJoinedIntoItsParentLeavesNoMarkerAlone(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let merged = document.mergeWithPrevious(at: 1)
        #expect(merged != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A task's marker and box on a line of their own interrupt a paragraph right above, as an item with text does: no
    /// blank line loosens the list, whatever opens on the lines after (an ordered item past 1 among them).
    @Test(arguments: [
        ("- a\n  - [ ] x\n    # h\n", 1..<2, "- a\n  - [ ] \n    # h\n"),
        ("- a\n  - [ ] x\n    > q\n    3. b\n", 1..<3, "- a\n  - [ ] \n    3. b\n")
    ])
    func aTasksOwnMarkerLineUnderAParagraphStaysTight(source: String, deleted: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(deleted)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A marker line kept from the file already parts the paragraph before from what opens after it: no blank line goes
    /// under it, which would end the item it opens.
    @Test(arguments: [
        ("q\n\n-\n  - r\n", "", "q\n\n-\n  -\n"),
        ("- q\n  - [ ] \n    - r\n", "", "- q\n  - [ ] \n    -\n"),
        ("p\n\n-\n  2. x\n", "zx", "p\n\n-\n  2. zx\n")
    ])
    func aKeptMarkerLineNeedsNoBlankLineUnderIt(source: String, text: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.replaceText(in: 0..<document.content(at: 1).length, ofLeaf: 1, with: text)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Markers on lines of their own, one per item, are written afresh one per line where their prefixes change (here
    /// a renumbered item before a task item), whether this save or the file put them there.
    @Test
    func markersOnLinesOfTheirOwnStayOnePerLineWhenRenumbered() {
        var written = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3. x\n   - [ ] y\n     # h\n"))
        written.delete(2..<4)
        written = MarkdownSerializer.serialize(written).document
        let read = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3.\n   - [ ] \n     # h\n"))
        for var document in [written, read] {
            _ = document.split(at: DocumentPosition(index: 0, offset: 1))
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == "1. a\n2.\n3. b\n4.\n   - [ ] \n     # h\n")
            #expect(!serialized.isReparsed)
        }
    }

    /// An item whose marker a save puts on its first block's line, unlike it was read, is recorded so on all its
    /// blocks: they stay one item's to a block style, which quotes them as one with its list. So is one whose marker
    /// goes onto a line of its own (a task item now starting with a heading).
    @Test
    func anItemsBlocksAgreeOnWhereItsMarkerIs() {
        var document = MarkdownParser.parse(SourceBuffer("- x\n-\n  a\n\n  b\n"))
        document.delete(0..<1)
        var saved = MarkdownSerializer.serialize(document).document
        #expect(saved.leaves[0].containers == saved.leaves[1].containers)
        saved.apply(.quote, to: 0..<2)
        let serialized = MarkdownSerializer.serialize(saved)
        #expect(String(utf8: serialized.bytes) == "> - a\n>\n>   b\n")
        #expect(!serialized.isReparsed)
        var boxed = MarkdownParser.parse(SourceBuffer("- [ ] x\n  # h\n\n  more\n"))
        boxed.delete(0..<1)
        let written = MarkdownSerializer.serialize(boxed).document
        #expect(written.leaves[0].containers == written.leaves[1].containers)
        // Two items changed on one line; the inner one closing leaves the outer one's change for its later blocks.
        var nested = MarkdownParser.parse(SourceBuffer("- [ ] x\n  - [ ] y\n    # h\n\n  more\n\n  > q\n"))
        nested.delete(0..<2)
        let both = MarkdownSerializer.serialize(nested)
        #expect(String(utf8: both.bytes) == "- [ ] \n  - [ ] \n    # h\n\n  more\n\n  > q\n")
        #expect(Set(both.document.leaves.map { $0.containers.frames[0] }).count == 1)
        #expect(columns(of: both.document) == columns(of: MarkdownParser.parse(SourceBuffer(bytes: both.bytes))))
    }

    /// A wide item's marker that can't move right to keep its text column (it would reach the text of the item closing
    /// above) sets a column of its own, which the saved model takes, with what's inside it as the file reads it: a
    /// later save writes its blocks where they read.
    @Test
    func aMarkerAtTheLineStartKeepsTheColumnItSets() {
        var document = MarkdownParser.parse(SourceBuffer("- x\n-   a\n    - [ ] b\n      # h\n- c\n"))
        document.delete(1..<3)
        let first = MarkdownSerializer.serialize(document)
        #expect(columns(of: first.document) == columns(of: MarkdownParser.parse(SourceBuffer(bytes: first.bytes))))
        var saved = first.document
        saved.duplicate(1..<2)
        let serialized = MarkdownSerializer.serialize(saved)
        #expect(String(utf8: serialized.bytes) == "- x\n-\n    - [ ] \n      # h\n-\n  -   [ ] \n      # h\n- c\n")
        #expect(!serialized.isReparsed)
    }

    /// An item whose marker alone sets a text column other than its frame's (moved right only as far as CommonMark
    /// allows, or not at all where that would reach the item closing above) has the blocks copied after it checked: at
    /// the old column, indented code or HTML would read with spaces gained, so such a save reads the file again. Any
    /// other saves as it is, its model reading as the file does, items nested in it (and theirs) included.
    @Test(arguments: [
        ("- x\n-   a\n    - [ ] b\n\n    p\n\n        code\n", 1..<2, false),
        ("- x\n-   a\n    - [ ] b\n\n    <!-- c\n      d -->\n", 1..<2, false),
        (" -    a\n      - [ ] b\n        # h\n\n      q\n\n          code\n", 0..<1, false),
        ("- x\n-   a\n    - [ ] b\n\n    p\n", 1..<2, true),
        (" -    a\n      - [ ] b\n        # h\n\n      q\n", 0..<1, true),
        (" 1.    a\n       - [ ] b\n         # h\n\n       q\n", 0..<1, true),
        ("- x\n-   a\n    -   b\n        - [ ] c\n          # h\n\n            code\n- d\n", 1..<3, true),
        // An HTML block after the item, which its old column kept out: its first line's indent now reaches the item.
        ("- x\n-   a\n    - [ ] b\n      # h\n\n   <div>\n   hi\n   </div>\n", 1..<2, false),
        // An item nested in one whose column moved, its own marker past what CommonMark allows from there.
        ("- x\n-   a\n    -   b\n        - [ ] c\n          # h\n\n     <div>\n     hi\n     </div>\n", 1..<4, false),
        // A paragraph after the item, which the check of the item's blocks takes in too.
        ("- x\n-   a\n    - [ ] b\n      # h\n\n  p\n", 1..<2, true)
    ])
    func anItemWhoseTextColumnMovesHasItsBlocksChecked(source: String, deleted: Range<Int>, savesAsIs: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(deleted)
        let serialized = MarkdownSerializer.serialize(document)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))
        let texts = { (document: MarkdownDocument) in document.leaves.indices.map { PlainTextProjection.text(of: document.content(at: $0)) } }
        #expect(serialized.isReparsed || texts(reread) == texts(document))
        #expect(serialized.isReparsed || columns(of: serialized.document) == columns(of: reread))
        #expect(serialized.isReparsed != savesAsIs)
    }

    /// A marker line after another in the same separator keeps its item's column: the first already closed the item
    /// above, so only its enclosing item's text bounds it. An HTML block after it, short of its text, keeps its indent
    /// (one trimmed only where it reaches the text of the item closing above).
    @Test
    func aLaterMarkerLineKeepsItsColumn() {
        let source = "- x\n-\n     -\n       - [ ] \n         # h\n\n"
        var html = MarkdownParser.parse(SourceBuffer(source + "     <div>\n     hi\n     </div>\n"))
        html.apply(.heading(2), to: 1..<2)
        var code = MarkdownParser.parse(SourceBuffer(source + "       p\n\n           code\n"))
        code.apply(.heading(2), to: 1..<2)
        var renumbered = MarkdownParser.parse(SourceBuffer("1. x\n2.\n     -\n       - [ ] \n         # h\n\n      <div>\n      hi\n      </div>\n"))
        _ = renumbered.split(at: DocumentPosition(index: 0, offset: 0))
        for (document, expected) in [
            (html, "- x\n\n-\n     -\n       - [ ] \n         ## h\n\n     <div>\n     hi\n     </div>\n"),
            (code, "- x\n-\n     -\n       - [ ] \n         ## h\n\n       p\n\n           code\n"),
            (renumbered, "1.\n\n2. x\n3.\n     -\n       - [ ] \n         # h\n\n      <div>\n      hi\n      </div>\n")
        ] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == expected)
            #expect(!serialized.isReparsed)
            #expect(columns(of: serialized.document) == columns(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
        }
    }

    /// A block whose indent is read against an item's moved text column has its trimmed first line checked even past
    /// blank lines left by an emptied paragraph between them: such a save reads the file again, as the old column
    /// kept the indent.
    @Test(arguments: ["  <div>\n  hi\n  </div>\n", "  [r]: /u\n"])
    func aBlockReadAgainstAMovedColumnPastBlankLinesIsChecked(block: String) {
        var document = MarkdownParser.parse(SourceBuffer("- x\n-   a\n    - [ ] b\n      # h\n\npara\n\n" + block))
        _ = document.replaceText(in: 0..<4, ofLeaf: 4, with: "")
        document.delete(1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        let texts = { (document: MarkdownDocument) in document.leaves.indices.map { PlainTextProjection.text(of: document.content(at: $0)) } }
        #expect(serialized.isReparsed || texts(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))) == texts(document))
    }

    /// An HTML block first in an item whose marker sits on a line of its own keeps its indent past an item closing
    /// above: the marker line closed that item, so nothing takes the block in.
    @Test(arguments: [
        ("1. x\n2.\n    <div>\n    y\n    </div>\n", "1.\n2. x\n3.\n    <div>\n    y\n    </div>\n"),
        ("1. x\n2. [ ] \n      <div>\n      y\n      </div>\n", "1.\n2. x\n3. [ ] \n      <div>\n      y\n      </div>\n")
    ])
    func htmlFirstInAnItemOnItsOwnLineKeepsItsIndent(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.split(at: DocumentPosition(index: 0, offset: 0))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// An HTML or raw block starting indented, first in items opening at it, gets their markers on lines of their own (a
    /// marker would take its indent, its own text, for the spaces after it), and keeps that indent, which nothing
    /// above takes in once those lines close the item there: an edit to the item before (a heading, Return, a delete),
    /// or Replace or Tab rebuilding its separator.
    @Test
    func anIndentedHTMLBlockFirstInItsItemsKeepsItsIndent() {
        let task = "- a\n-\n  - [ ] \n      <div>\n      x\n      </div>\n"
        var heading = MarkdownParser.parse(SourceBuffer(task))
        heading.apply(.heading(2), to: 0..<1)
        var split = MarkdownParser.parse(SourceBuffer(task))
        _ = split.split(at: DocumentPosition(index: 0, offset: 1))
        var deleted = MarkdownParser.parse(SourceBuffer("- a\n- b\n  - [ ] c\n\n      <div>\n      x\n      </div>\n"))
        deleted.delete(1..<3)
        var raw = MarkdownParser.parse(SourceBuffer("1. a\n2.\n   - [ ] \n       [r]: /u\n"))
        raw.apply(.heading(2), to: 0..<1)
        var lone = MarkdownParser.parse(SourceBuffer("- a\n- [ ] \n    <div>\n    x\n    </div>\n"))
        lone.apply(.heading(2), to: 0..<1)
        var replaced = MarkdownParser.parse(SourceBuffer("- a\n\nx\n\n-\n    <div>\n    y\n    </div>\n"))
        _ = replaced.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        var indented = MarkdownParser.parse(SourceBuffer("- a\n- b\n-\n    <div>\n    y\n    </div>\n"))
        _ = indented.indentItem(at: 1)
        var definition = MarkdownParser.parse(SourceBuffer("1. x\n2.\n    [r]: /u\n"))
        _ = definition.split(at: DocumentPosition(index: 0, offset: 0))
        var tabbed = MarkdownParser.parse(SourceBuffer("- a\n- b\n\n  \t<div>\n  \tx\n  \t</div>\n"))
        tabbed.delete(1..<2)
        // Under a paragraph still open, the bare marker line gets a blank line before it.
        var underParagraph = MarkdownParser.parse(SourceBuffer("- p\n  - q\n       <div>\n       x\n       </div>\n"))
        underParagraph.delete(1..<2)
        for document in [heading, split, deleted, raw, lone, replaced, indented, definition, tabbed, underParagraph] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(!serialized.isReparsed)
            #expect(blockTexts(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))) == blockTexts(of: document))
        }
        // Typed into once written so, it keeps the indent: the marker lines kept from the file closed the item above.
        var typed = MarkdownSerializer.serialize(deleted).document
        let end = typed.content(at: 1).length
        _ = typed.replaceText(in: end..<end, ofLeaf: 1, with: "z")
        let serialized = MarkdownSerializer.serialize(typed)
        #expect(String(utf8: serialized.bytes) == "- a\n-\n  - [ ] \n      <div>\n      x\n      </div>z\n")
        #expect(!serialized.isReparsed)
    }

    /// A line meets a paragraph right above with the first container it opens, which interrupts it unless it's an empty
    /// item or an ordered one past 1: a quote's `>`, whatever follows (an empty item, one numbered 2), or an item with
    /// another's marker after it. No blank line goes between them to loosen the list.
    @Test(arguments: [
        ("- p\n  > - q\n  >    <div>\n  >    </div>\n- n\n", true, "- p\n  > -\n  >    <div>\n  >    </div>\n- n\n"),
        ("- p\n  > - q\n- n\n", false, "- p\n  > -\n- n\n"),
        ("- p\n  > 2. q\n- n\n", false, "- p\n  > 2.\n- n\n"),
        ("- a\n  - - b\n", false, "- a\n  - -\n"),
        ("- p\n  - 2. x\n", false, "- p\n  - 2.\n"),
        // A task's box, written after its marker, is more on the line.
        ("- p\n  - [ ] x\n- q\n", false, "- p\n  - [ ] \n- q\n")
    ])
    func aLineOpeningMoreThanAnEmptyItemNeedsNoBlankLine(source: String, deletes: Bool, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        if deletes {
            document.delete(1..<2)
        } else {
            _ = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        }
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A block that starts indented (a paragraph a space in, as read), made an item's first under an item closing above,
    /// leaves the indent to the marker: the spaces after it set the item's text column.
    @Test(arguments: [
        ("- a\n\n para\n", BlockStyle.bulletedList, "- a\n- para\n"),
        ("1. a\n\n  para\n", BlockStyle.numberedList, "1. a\n2. para\n"),
        // An item of a list of its own, which the item above can't take the indent into.
        ("-    a\n\n para\n", BlockStyle.numberedList, "-    a\n\n1. para\n")
    ])
    func aBlockOpeningAnItemLeavesItsIndentToTheMarker(source: String, style: BlockStyle, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.apply(style, to: 1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Typing after a separator of marker lines kept from the file keeps them byte for byte: a line holds the markers
    /// of the items opening on it (an item whose first block is a list opening there, then that list's item), up to
    /// one opening on a line of its own.
    @Test(arguments: [
        ("- [X] \n  # h\n", 0, "- [X] \n  # zh\n"),
        ("1)\n   - [X] \n     # h\n", 0, "1)\n   - [X] \n     # zh\n"),
        ("- a\n- - \n    x\n", 1, "- a\n- - \n    zx\n"),
        ("1. a\n2. - \n     - [ ] \n       # h\n", 1, "1. a\n2. - \n     - [ ] \n       # zh\n")
    ])
    func typingKeepsTheMarkerLinesBeforeItsBlock(source: String, leaf: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "z")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A separator whose marker lines include a quote's (an item opening with an empty quote line, then the quote's own
    /// item) reads back after typing or renumbering: only the items before any quote are taken for its marker lines,
    /// since where a quote's lines break isn't held.
    @Test
    func aSeparatorWithAQuotesMarkerLineReadsBack() {
        var typed = MarkdownParser.parse(SourceBuffer("- a\n- >\n  > -\n  >   x\n"))
        _ = typed.replaceText(in: 0..<0, ofLeaf: 1, with: "z")
        var renumbered = MarkdownParser.parse(SourceBuffer("1. a\n2. >\n   > -\n   >   x\n"))
        _ = renumbered.split(at: DocumentPosition(index: 0, offset: 1))
        for document in [typed, renumbered] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(!serialized.isReparsed)
            #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
        }
    }

    /// Marker lines rewritten where their prefixes change, fewer than the items opening on lines of their own (the
    /// last one inside a quote that opens after them), put the markers left over on the earliest line, not dropping
    /// them.
    @Test
    func markerLinesFewerThanTheirItemsKeepEveryMarker() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3.\n   -\n     >\n     > -\n     >   x\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// A wide item's marker moved right would reach the text of the item closing above, where it reads as more of it:
    /// it stays at the line's start instead.
    @Test
    func aMarkerAloneStaysShortOfTheItemClosingAbove() {
        var document = MarkdownParser.parse(SourceBuffer("- z\n-   a\n    - [ ] b\n"))
        document.delete(1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- z\n-\n    - [ ] b\n")
        #expect(!serialized.isReparsed)
    }

    /// A task item read with its marker on a line of its own, whose block becomes a paragraph, has its marker on that
    /// paragraph's line from then on: a later save keeping the lines before it doesn't take the marker for written.
    @Test(arguments: [
        ("- [ ] \n  - \n    - [x] \n      # h\n", "- [ ] \n  -\n    - [x] zh\n"),
        ("-\n  - [ ] \n    # h\n", "-\n  - [ ] zh\n")
    ])
    func aMarkerMovedOntoItsParagraphsLineStaysThereAcrossSaves(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let last = document.leaves.count - 1
        document.changeKind(at: last, to: .paragraph)
        var saved = MarkdownSerializer.serialize(document).document
        _ = saved.replaceText(in: 0..<0, ofLeaf: last, with: "z")
        let serialized = MarkdownSerializer.serialize(saved)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }
}

/// Each leaf's list frames as their text columns, and whether their markers sit on lines of their own: what a saved
/// model must hold for its file to read as it does.
private func columns(of document: MarkdownDocument) -> [[String]] {
    document.leaves.map { leaf in
        leaf.containers.frames.compactMap { frame in
            frame.listItem.map { "\($0.contentIndent)\($0.opensOnOwnLine ? " on its own line" : "")" }
        }
    }
}

/// The text of each HTML and raw block in `document`, whose bytes, leading spaces included, are their content.
private func blockTexts(of document: MarkdownDocument) -> [String] {
    document.leaves.indices.compactMap { index in
        switch document.leaves[index].kind {
        case .htmlBlock, .raw: PlainTextProjection.text(of: document.content(at: index))
        default: nil
        }
    }
}

private func spot(_ index: Int, _ offset: Int) -> DocumentPosition {
    DocumentPosition(index: index, offset: offset)
}
