import Foundation
import Testing

@testable import MarkneatKit

/// Where a list item ends, as Markdown reads it, after edits that once made a save read it differently: an item opened
/// by its marker alone (a blank line after it ends it), an empty item typed into, a quote's `>` written without its
/// space, quotes side by side in a tight item, and blocks a quote or a copy puts in or past a list.
extension DocumentEditTests {
    enum ItemShift: Sendable, CustomStringConvertible {
        case indent(Int)
        case outdent(Int)

        var description: String {
            switch self {
            case .indent(let leaf): "Tab at \(leaf)"
            case .outdent(let leaf): "⇧Tab at \(leaf)"
            }
        }
    }

    /// An item whose first line is its marker alone (`-`, `- [ ] `) ends at a blank line, so more of it written after
    /// one would leave it: blocks moved into it follow it directly, whatever separator they had.
    @Test(arguments: [
        ("- a\n\n-\n\n- c\n", ItemShift.indent(2), "- a\n\n-\n  - c\n"),
        ("- f\n\n\n- [ ] \n\n- [ ] b\n", .indent(2), "- f\n\n\n- [ ] \n  - [ ] b\n"),
        ("> - a\n>\n> -\n>\n> - c\n", .indent(2), "> - a\n>\n> -\n>   - c\n"),
        ("- a\n\n  -\n  - c\n\n- d\n", .outdent(1), "- a\n\n-\n  - c\n\n- d\n"),
        // The marker line of an item opening on a line of its own stays, though the blank line before it goes.
        ("- a\n\n-\n\n- [ ] \n  ## H\n", .indent(2), "- a\n\n-\n  - [ ] \n    ## H\n")
    ])
    func nothingInAnItemOpenedByItsMarkerAloneFollowsABlankLine(source: String, shift: ItemShift, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let shifted = switch shift {
        case .indent(let leaf): document.indentItem(at: leaf)
        case .outdent(let leaf): document.outdentItem(at: leaf)
        }
        #expect(shifted)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// An item emptied of its text loses the blank line before what follows in it (but not a nested item's marker on
    /// a line of its own), and gets it back once typed in.
    @Test(arguments: [
        ("- a\n\n  b\n", 0, "-\n  b\n"),
        ("- a\n\n  - [ ] \n    ## H\n", 0, "-\n  - [ ] \n    ## H\n"),
        (">> - a\n>>\n>>   b\n", 0, ">> -\n>>   b\n"),
        // In a quote in an item, whose indent comes before the `>`.
        ("- y\n\n  > - a\n  >\n  >   b\n", 1, "- y\n\n  > -\n  >   b\n"),
        // An item opening on the same line, before the emptied one.
        ("- - a\n\n    c\n", 0, "- -\n    c\n")
    ])
    func anEmptiedItemKeepsWhatFollowsInIt(source: String, leaf: Int, emptiedForm: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: leaf, with: "")
        #expect(emptied)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == emptiedForm)
        #expect(!serialized.isReparsed)
        let typed = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "a")
        #expect(typed)
        #expect(written(document) == source)
    }

    /// Typed into after a save wrote it emptied, without the blank line before what follows in it, an item gets that
    /// line back: a loose item has one between its blocks, and a block right under its text could read as more of it.
    @Test(arguments: [
        "- a\n\n  b\n", "- a\n\n      code\n", "> - a\n>\n>   b\n", "- [ ] a\n\n  b\n", "1. a\n\n   b\n",
        // A block that isn't text gets its blank line back too, which keeps the list loose.
        "- a\n\n  - c\n", "- a\n\n  > q\n", "- a\n\n  # H\n", "- a\n\n  ```\n  x\n  ```\n- b\n",
        // Blocks that would read differently right under text.
        "- a\n\n  Foo\n  ---\n", "- a\n\n  2. x\n", "- a\n\n  [r]: /u\n", "- a\n\n  -\n", "- a\n\n  <x>\n",
        // A nested task's marker on a line of its own; and a sibling item, not more of the item, after it.
        "- a\n\n  - [ ] \n    ## H\n", "- a\n- b\n\n- c\n"
    ])
    func anItemTypedIntoAfterASaveEmptiedItKeepsWhatFollowsApart(source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        #expect(emptied)
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        document = saved.document
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "a")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == source)
        #expect(!serialized.isReparsed)
    }

    /// A paragraph emptied in the middle of an item, saved, and typed into again leaves the block after it as written.
    @Test
    func aMiddleParagraphTypedIntoAfterASaveLeavesTheBlockAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n  b\n\n\tc\n"))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        document = MarkdownSerializer.serialize(document).document
        let typed = document.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- a\n\n  x\n\n\tc\n")
        #expect(!serialized.isReparsed)
    }

    /// An item and the empty item nested in it, both emptied and saved, then the outer one typed into: the nested
    /// marker, alone on its line, goes past a blank line under the text, where it would underline it.
    @Test(arguments: [
        ("- a\n  - b\n", "- x\n\n  -\n"),
        ("1. a\n   1. b\n", "1. x\n\n   1.\n"),
        ("> - a\n>   - b\n", "> - x\n>\n>   -\n")
    ])
    func anEmptiedItemsEmptyChildStaysAnItemWhenTypedInto(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "") && document.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        #expect(emptied)
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        document = saved.document
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// An emptied paragraph that opens a quote is an empty quote, which ends the list before it as the quote did: the
    /// blocks after it stay as written.
    @Test(arguments: ["- a\n\n> x\n\n  b\n", "- a\n\n> x\n\n  <div>\n  hi\n  </div>\n", "- a\n\n> x\n\n      code\n"])
    func anEmptiedQuoteStillEndsTheListBeforeIt(source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == source.replacingOccurrences(of: "> x", with: ">"))
        #expect(!serialized.isReparsed)
    }

    /// Blocks under a list item whose indent stays short of the item's text (a fence indented two spaces under `1.`)
    /// aren't in it, and stay as they were written when the item is edited.
    @Test(arguments: [
        ("1. Install:\n\n  ```sh\n  npm install\n  ```\n\n2. Run\n", "1. xInstall:\n\n  ```sh\n  npm install\n  ```\n\n2. Run\n"),
        ("- a\n\n <div>\n hi\n </div>\n", "- xa\n\n <div>\n hi\n </div>\n"),
        ("1.   a\n\n    code\n", "1.   xa\n\n    code\n"),
        ("> 1. a\n>\n>  b\n", "> 1. xa\n>\n>  b\n"),
        // Spaces before a `>` belong to the marker, not the indent.
        ("> - a\n>\n   > b\n", "> - xa\n>\n   > b\n"),
        ("> 1. a\n>\n>\tb\n", "> 1. xa\n>\n>\tb\n")
    ])
    func blocksShortOfAnItemsTextStayAsWrittenWhenItsEdited(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Text typed into a block that had none leaves the separator of the block after it alone, unless that block is
    /// more of an item the empty block opened: the block after an emptied heading stays right under it.
    @Test(arguments: [
        ("# H\npara\n", 0, "# x\npara\n"),
        ("#\npara\n", 0, "# x\npara\n"),
        ("Install:\n- a\n- b\n", 0, "x\n- a\n- b\n"),
        ("```\n```\npara\n", 0, "```\nx\n```\npara\n"),
        // An item's text typed in again, with a sibling item, not more of it, right after.
        ("- a\n- b\n\n- c\n", 0, "- x\n- b\n\n- c\n"),
        // Or with more of it right after, as the file had it (no save wrote the item empty in between).
        ("- a\n  - c\n\n- d\n", 0, "- x\n  - c\n\n- d\n"),
        // An item's empty heading or code, which write more than the marker, have the block after them as written.
        ("- #\n  para\n\n- b\n", 0, "- # x\n  para\n\n- b\n"),
        ("- ```\n  ```\n  para\n\n- b\n", 0, "- ```\n  x\n  ```\n  para\n\n- b\n")
    ])
    func typingIntoAnEmptyBlockKeepsTheSeparatorAfterIt(source: String, leaf: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        // A block empty as read is typed into as it is.
        let length = document.content(at: leaf).length
        let emptied = length == 0 || document.replaceText(in: 0..<length, ofLeaf: leaf, with: "")
        let typed = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "x")
        #expect(emptied && typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Typing into an item's text leaves the separator before more of the item as it was.
    @Test
    func typingIntoAnItemKeepsTheSeparatorAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  - c\n\n- d\n"))
        let typed = document.replaceText(in: 1..<1, ofLeaf: 0, with: "x")
        #expect(typed)
        #expect(written(document) == "- ax\n  - c\n\n- d\n")
    }

    /// Typing into an item leaves the next one as written when its marker sits on a line of its own before its text
    /// (`- >` opening an empty quote line too): that line opens the item, so the text's indent reads as more of it, and
    /// the marker isn't written again.
    @Test(arguments: [
        ("- a\n- >\n  > q\n", 0, "- xa\n- >\n  > q\n"),
        ("- a\n- >\n  >\n  > q\n", 0, "- xa\n- >\n  >\n  > q\n"),
        ("1. a\n2. >\n   >\n   > q\n", 0, "1. xa\n2. >\n   >\n   > q\n"),
        ("> - a\n> - >\n>   > q\n", 0, "> - xa\n> - >\n>   > q\n"),
        ("- a\n- - >\n    > q\n", 0, "- xa\n- - >\n    > q\n"),
        ("- a\n- >\n  > - b\n", 0, "- xa\n- >\n  > - b\n"),
        ("- a\n  - b\n- >\n  > q\n", 1, "- a\n  - xb\n- >\n  > q\n"),
        ("- a\n- >\n  > ```\n  > q\n  > ```\n", 0, "- xa\n- >\n  > ```\n  > q\n  > ```\n")
    ])
    func typingIntoAnItemLeavesTheNextOnesMarkerLine(source: String, leaf: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let typed = document.replaceText(in: 0..<0, ofLeaf: leaf, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// An untouched item after a pasted list it would nest in gets its marker afresh, judged by its own separator and the
    /// block written right before: not by a marker line earlier in the file, nor reset by blank lines kept from
    /// paragraphs emptied and saved between them.
    @Test
    func anItemAfterAPastedListIsJudgedByWhatComesRightBefore() {
        var marked = MarkdownParser.parse(SourceBuffer("-\n  x\n\n***\n\n  - b\n"))
        marked.paste(DocumentFragment(markdown: "* a\n"), at: DocumentPosition(index: 1, offset: 1))
        var emptied = MarkdownParser.parse(SourceBuffer("***\n\np\n\nq\n\n  - b\n"))
        _ = emptied.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        _ = emptied.replaceText(in: 0..<1, ofLeaf: 2, with: "")
        emptied = MarkdownSerializer.serialize(emptied).document
        emptied.paste(DocumentFragment(markdown: "* a\n"), at: DocumentPosition(index: 0, offset: 1))
        for (document, expected) in [(marked, "-\n  x\n\n***\n\n* a\n\n-   b\n"), (emptied, "***\n\n* a\n\n\n\n\n\n-   b\n")] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == expected)
            #expect(!serialized.isReparsed)
        }
    }

    /// An empty item opened by its marker moved right to keep its text column (a new item after a wide-spaced one),
    /// with a block moved into it, takes it directly under the marker.
    @Test
    func anEmptyItemWithItsMarkerMovedRightTakesWhatsMovedIn() {
        var document = MarkdownParser.parse(SourceBuffer("-   a\n\n-   b\n"))
        let made = document.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(made == 1)
        let indented = document.indentItem(at: 2)
        #expect(indented)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "-   a\n\n  -\n    - b\n")
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Blocks that write markers alone without being empty (a spaced divider, a task whose text is `-`) end no item at a
    /// blank line: the blocks after them in their items stay as written, through edits elsewhere.
    @Test(arguments: ["- * * *\n\n  para\n\nlater\n", "- [ ] -\n\n  para\n\nmid\n\nlater\n", "> 1. * * *\n>\n>    para\n\nlater\n"])
    func blocksWritingMarkersAloneAreNoEmptyItems(source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(written(document) == source)
        let typed = document.replaceText(in: 0..<0, ofLeaf: document.leaves.count - 1, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == source.replacingOccurrences(of: "later", with: "xlater"))
        #expect(!serialized.isReparsed)
    }

    /// An item emptied of text that followed its marker by more than a space takes its text column from the marker
    /// alone, nearer than its later blocks were written for: never written so they read as something else unnoticed.
    @Test(arguments: ["-   a\n\n        code\n", "1.  a\n\n        code\n", "-   a\n\n    b\n\n        code\n"])
    func anItemEmptiedOfWideSpacedTextChangesNothingUnnoticed(source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        #expect(emptied)
        let serialized = MarkdownSerializer.serialize(document)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))
        #expect(serialized.isReparsed || DocumentSignature(reread) == DocumentSignature(document))
    }

    /// An emptied item's marker alone, with an emptied item nested in it right after: no blank line goes between, as
    /// one would under text (where a marker alone would underline it).
    @Test
    func anEmptyItemNestedInAnEmptiedOneFollowsItDirectly() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  - b\n"))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 0, with: "") && document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "-\n  -\n")
        #expect(!serialized.isReparsed)
    }

    /// An empty item that changes and stays empty (a task box added) still ends at the blank line after it, so the
    /// indented block past that line stays as written.
    @Test
    func aBlockAfterAnEmptyItemThatStaysEmptyIsKept() {
        var document = MarkdownParser.parse(SourceBuffer("-\n\n  foo\n"))
        _ = document.apply(.taskList, to: 0..<1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- [ ] \n\n  foo\n")
        #expect(!serialized.isReparsed)
    }

    /// Text typed into an empty item followed by a blank line and an indented block (which the empty item didn't take)
    /// leaves the block out of the item, as it was: written with its indent, it would read as more of the item now.
    @Test(arguments: [
        ("-\n\n  foo\n", "- x\n\nfoo\n"),
        ("-\n\n      code\n", "- x\n\n```\n  code\n```\n"),
        ("> -\n>\n>   foo\n", "> - x\n>\n> foo\n")
    ])
    func typingIntoAnEmptyItemLeavesTheBlockAfterItOut(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(written(document) == source)
        let caret = DocumentPosition(index: 0, offset: 0)
        let typed = document.replaceText(from: caret, to: caret, with: "x")
        #expect(typed != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A quote written `>>` places the lines in it as `> >` does: an emptied paragraph no longer closes the item above,
    /// so the line after it, indented as far as the item's text, is written without its indent; one indented less stays.
    @Test(arguments: [
        (">> - a\n>>\n>> x\n>>\n>>   b\n", 1, ">> - a\n>>\n>>\n>>\n> > b\n"),
        (">> - a\n>>\n>> x\n>>\n>>  b\n", 1, ">> - a\n>>\n>>\n>>\n>>  b\n"),
        // The spaces before a `>` are the marker's: past it, the line reaches the item's text.
        ("> - a\n>\n> x\n>\n   >   b\n", 1, "> - a\n>\n>\n>\n> b\n"),
        // A tab after `>` gives the marker its space and the rest of its width to the indent.
        ("> - a\n>\n> x\n>\n>\tb\n", 1, "> - a\n>\n>\n>\n> b\n"),
        // The spaces before a `>` in an item are the item's indent.
        ("- y\n\n  > - a\n  >\n  > x\n  >\n  >   b\n", 2, "- y\n\n  > - a\n  >\n  >\n  >\n  > b\n")
    ])
    func aQuoteWrittenWithoutItsSpaceStillPlacesWhatFollows(source: String, leaf: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: leaf, with: "")
        #expect(emptied)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A quote put right above another in a tight item gets a blank line between: `>` under `>` would continue it.
    @Test
    func quotesSideBySideInATightItemStayApart() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  > b\n- c\n"))
        _ = document.apply(.quote, to: 0..<1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- > a\n\n  > b\n- c\n")
        #expect(!serialized.isReparsed)
    }

    /// A quote taken off a block in the middle of a list item leaves the rest of the quote a quote of its own, still in
    /// that item, and the list it's in whole: the next item is still its second.
    @Test
    func aQuoteTakenOffPartOfAnItemLeavesItsListWhole() {
        var document = MarkdownParser.parse(SourceBuffer("1. > a\n   >\n   > b\n   >\n   > c\n2. d\n"))
        _ = document.apply(.quote, to: 1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "1. > a\n\n   b\n   > c\n2. d\n")
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
        #expect(document.shownNumber(ofItemAt: 0, around: 3) == 2)
    }

    /// A blank line taken out of a quote, where it sat between two items of a list, leaves two quotes, each with a list
    /// of its own.
    @Test
    func aBlankLineTakenOutOfAQuotedListPartsTheList() {
        var document = MarkdownParser.parse(SourceBuffer("> - a\n> - b\n"))
        let made = document.split(at: DocumentPosition(index: 0, offset: 1))
        let exited = made.map { document.exitContainer(at: $0) } ?? false
        #expect(exited)
        _ = document.apply(.quote, to: 1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "> - a\n\n\n\n> - b\n")
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Copies placed past the blocks ⌘D copied part a list that ran on past them, and join one they meet.
    @Test(arguments: [
        ("para\n\n- a\n- b\n", 0..<2, "para\n\n- a\n\npara\n\n- a\n- b\n"),
        ("- a\n\npara\n\n- b\n", 0..<2, "- a\n\npara\n\n- a\n\npara\n\n- b\n"),
        // A copy keeps its number, as Markdown reads a list starting there.
        ("1. a\n2. b\n\npara\n", 1..<3, "1. a\n2. b\n\npara\n\n2. b\n\npara\n"),
        ("1. a\n\np1\n\np2\n", 0..<3, "1. a\n\np1\n\np2\n\n1. a\n\np1\n\np2\n"),
        ("- a\n- b\n- c\n", 0..<2, "- a\n- b\n- a\n- b\n- c\n"),
        // Copied items number on from each other.
        ("1. a\n2. b\n\npara\n", 0..<3, "1. a\n2. b\n\npara\n\n1. a\n2. b\n\npara\n"),
        ("1. a\n   1. b\n", 0..<2, "1. a\n   1. b\n2. a\n   1. b\n"),
        ("1. a\n   1. b\n2. c\n", 0..<3, "1. a\n   1. b\n2. c\n3. a\n   1. b\n4. c\n"),
        // A list starting right after the copies stays as written.
        ("para\n\n- a\n    - b\n- c\n", 0..<1, "para\n\npara\n\n- a\n    - b\n- c\n"),
        ("para\n\n1. a\n5. b\n9. c\n", 0..<1, "para\n\npara\n\n1. a\n5. b\n9. c\n"),
        // Copies of two lists, between the items of the second, keep their markers: its later items join its copy.
        ("- a\n\n1. b\n2. c\n", 0..<2, "- a\n\n1. b\n\n- a\n\n1. b\n2. c\n"),
        ("* a\n* b\n\n- c\n- d\n", 1..<3, "* a\n* b\n\n- c\n\n* b\n\n- c\n- d\n"),
        ("- a\n\n  p\n- b\n", 1..<2, "- a\n\n  p\n\n  p\n\n- b\n"),
        // Items on both sides of a block: the first copy joins the list it lands after, the last starts one.
        ("- a\n\npara\n\n- b\n", 0..<3, "- a\n\npara\n\n- b\n- a\n\npara\n\n- b\n"),
        ("1. a\n\npara\n\n1. b\n", 0..<3, "1. a\n\npara\n\n1. b\n2. a\n\npara\n\n1. b\n"),
        // Copies of a nested item stay nested, as a list of their own where a copy parts them from it.
        ("- a\n\n  p\n\n  - n\n\n  q\n- b\n", 1..<3, "- a\n\n  p\n\n  - n\n\n  p\n\n  - n\n\n  q\n- b\n"),
        ("- a\n\n  para\n\n  - x\n- b\n", 1..<3, "- a\n\n  para\n\n  - x\n\n  para\n\n  - x\n\n- b\n"),
        // Copies keep their markers and numbers, and a list repeating one number goes on repeating it.
        ("- a\n\n1. b\n", 0..<2, "- a\n\n1. b\n\n- a\n\n1. b\n"),
        ("3. n\n9. m\n\npara\n", 0..<3, "3. n\n9. m\n\npara\n\n3. n\n9. m\n\npara\n"),
        ("1. a\n1. b\n1. c\n", 1..<2, "1. a\n1. b\n1. b\n1. c\n")
    ])
    func duplicatesPastAListKeepItAsMarkdownReadsIt(source: String, range: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let copies = document.duplicate(range)
        // Each copied item is one item: its blocks share its frame.
        for index in copies.dropFirst() {
            let (above, frames) = (document.leaves[index - 1].containers.frames, document.leaves[index].containers.frames)
            if let first = frames.first, let previous = above.first, first.id == previous.id {
                #expect(first == previous)
            }
        }
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// ⌘D on items with the empty paragraph Return left between them copies them as one list, as the file reads them:
    /// the copied item past that paragraph still follows the one before it.
    @Test
    func duplicatesPastAnEmptyParagraphKeepTheirListWhole() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        document.duplicate(0..<3)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- a\n\n\n\n- b\n- a\n\n\n\n- b\n")
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// ⇧Tab on an empty item holding a nested list takes the item out of its list: the empty block it leaves writes
    /// nothing, so the nested items it held read as more of that list.
    @Test
    func anEmptyItemTakenOutOfItsListLeavesItsItemsInIt() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n   1. c\n   2. d\n"))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        let outdented = document.outdentItem(at: 1)
        #expect(emptied && outdented)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "1. a\n\n\n\n2. c\n3. d\n")
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Each block with text the file writes, by the lists it's in: for every item around it, which list (numbered in the order lists
    /// first appear), which item of it, and the number an ordered one shows. `BlockSignature` leaves out which list an
    /// item continues and the numbers. A note an edit left opening no definition, which the model keeps one leaf, writes
    /// a block for each its text reads as (`MarkdownDocument.blockKinds(ofDefinition:content:references:)`).
    static func lists(of document: MarkdownDocument) -> [[String]] {
        var lists: [UInt64: Int] = [:]
        var items: [UInt64: Int] = [:]
        var counts: [UInt64: Int] = [:]
        return document.leaves.indices.flatMap { index -> [[String]] in
            let frames = document.leaves[index].containers.frames
            for case .listItem(let item) in frames where items[item.itemID] == nil {
                lists[item.listID] = lists[item.listID] ?? lists.count
                counts[item.listID, default: 0] += 1
                items[item.itemID] = counts[item.listID]
            }
            // A paragraph showing only spaces writes blank lines, as an empty one does: the file has no block there.
            let content = document.content(at: index)
            guard content.length > 0, !document.writesBlankLines(document.leaves[index]) else {
                return []
            }
            let entry = frames.enumerated().compactMap { depth, frame in
                frame.listItem.map { item in
                    let number = item.marker.isOrdered ? document.shownNumber(ofItemAt: depth, around: index).map { "#\($0)" } : nil
                    return "\(lists[item.listID] ?? -1).\(items[item.itemID] ?? -1)\(number ?? "")"
                }
            }
            let blocks = MarkdownDocument.blockKinds(
                ofDefinition: document.leaves[index].kind,
                content: content,
                references: document.references
            )?.count ?? 1
            return Array(repeating: entry, count: blocks)
        }
    }
}
