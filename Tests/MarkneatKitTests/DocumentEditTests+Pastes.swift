import Foundation
import Testing

@testable import MarkneatKit

/// Pastes and copies that once saved lists differently than the view showed them: items reopened after another item of
/// their list, lists running on past a block that parts them, and numbers read from a different start.
extension DocumentEditTests {
    /// Pasted into an item's text, the pasted items join its list, the rest of the target item goes with the last of
    /// them, and blocks after an item go into it.
    @Test(arguments: [
        ("1. a\n2. b\n3. c\n", "para\n\n1. p\n2. q\n", DocumentPosition(index: 1, offset: 0), "1. a\n2. para\n3. p\n4. qb\n5. c\n"),
        ("- a\n\n  q\n", "- x\n- y\n", DocumentPosition(index: 0, offset: 1), "- ax\n\n- y\n\n  q\n"),
        ("1. a\n2. b\n   - nested\n3. c\n", "x\n\n1. p\n", DocumentPosition(index: 1, offset: 1), "1. a\n2. bx\n3. p\n   - nested\n4. c\n"),
        ("10) foo\n    - bar\n", "oo\n\n- bar\n", DocumentPosition(index: 0, offset: 3), "10) foooo\n11) bar\n    - bar\n"),
        ("- x\n- y\n", "- a\n\npara\n\n- b\n", DocumentPosition(index: 0, offset: 1), "- xa\n\n  para\n- b\n- y\n"),
        // A list repeating one number goes on repeating it.
        ("1. a\n1. b\n1. c\n", "- p\n- q\n", DocumentPosition(index: 1, offset: 1), "1. a\n1. bp\n1. q\n1. c\n"),
        // Before a task item, pasted lists stay their own, joining its list only where they meet it.
        ("- [ ] t\n", "---\n\n- a\n\npara\n\n- b\n", DocumentPosition(index: 0, offset: 0), "***\n\n- a\n\npara\n\n- b\n- [ ] t\n"),
        // Pasted at an item's start, a pasted item takes in the item's text, keeping its box; pasted before all of an
        // item (an empty one), the item starts after it.
        ("- [ ] a\n- [x] b\n", "- x\n", DocumentPosition(index: 0, offset: 0), "- [ ] xa\n- [x] b\n"),
        ("- a\n-\n- b\n", "-\n", DocumentPosition(index: 0, offset: 0), "-\n- a\n-\n- b\n"),
        // An empty item pasted last takes the second half as its text.
        ("- ab\n- c\n", "- x\n-\n", DocumentPosition(index: 0, offset: 1), "- ax\n- b\n- c\n"),
        // A pasted list joins one it meets, and one the rest of the target item holds joins one pasted at its end.
        ("- a\n\npara\n\n- b\n", "p\n\n- x\n- y\n", DocumentPosition(index: 1, offset: 4), "- a\n\nparap\n\n- x\n- y\n\n- b\n"),
        ("- a\n  - n\n", "x\n\n- s\n  - m\n", DocumentPosition(index: 0, offset: 1), "- ax\n- s\n  - m\n  - n\n"),
        // A pasted list whose first item joins the text before it starts at its next item's number, keeping its numbers.
        ("para\n", "3. n\n9. m\n12. o\n", DocumentPosition(index: 0, offset: 4), "paran\n\n9. m\n12. o\n"),
        // Joining a tight list keeps it tight.
        ("- a\n- b\n\npara\n", "- x\n- y\n", DocumentPosition(index: 2, offset: 0), "- a\n- b\n- x\n\nypara\n"),
        // A block pasted between an ordered list's items leaves the rest counting on.
        ("1. [ ] a\n2. [ ] b\n3. [ ] c\n", "***\n", DocumentPosition(index: 1, offset: 0), "1. [ ] a\n\n---\n\n2. [ ] b\n3. [ ] c\n"),
        // In a quote, a pasted task item is a plain item showing its box as text, as Markdown reads it there.
        ("> - a\n", "- [ ] t\n- [x] u\n", DocumentPosition(index: 0, offset: 1), "> - at\n> - [x] u\n"),
        ("> ab\n", "- [ ] t\n", DocumentPosition(index: 0, offset: 1), "> atb\n"),
        ("> ab\n", "- [ ] t\n- [x] u\n", DocumentPosition(index: 0, offset: 1), "> at\n>\n> ub\n"),
        ("> ***\n", "- [ ] \n- [x] u\n", DocumentPosition(index: 0, offset: 0), "> - [ ]\n> - [x] u\n>\n> ***\n"),
        // Before a divider or table an item starts with, pasted items go before the item, as items of its list (the
        // innermost, keeping the lists outside it whole); after a divider, after it.
        ("- ***\n", "- [ ] t\n", DocumentPosition(index: 0, offset: 0), "- [ ] t\n- ___\n"),
        ("1. a\n2. - ***\n", "- x\n", DocumentPosition(index: 1, offset: 0), "1. a\n2. - x\n   - ___\n"),
        ("- - ***\n", "- x\n", DocumentPosition(index: 0, offset: 0), "- - x\n  - ___\n"),
        ("1. | a |\n   | --- |\n   | 1 |\n", "- [ ] t\n", DocumentPosition(index: 0, offset: 0), "1. [ ] t\n2. | a |\n   | --- |\n   | 1 |\n"),
        ("- a\n- ***\n- b\n", "- x\n", DocumentPosition(index: 1, offset: 0), "- a\n- x\n- ___\n- b\n"),
        // Items of another list become items of the item's list, as pasted into its text, with its marker and spacing.
        ("- a\n- ***\n- b\n", "1. x\n", DocumentPosition(index: 1, offset: 0), "- a\n- x\n- ___\n- b\n"),
        ("1. a\n2. ***\n3. b\n", "- x\n- y\n", DocumentPosition(index: 1, offset: 0), "1. a\n2. x\n3. y\n4. ___\n5. b\n"),
        ("   -    a\n   -    ***\n   -    b\n", "1. x\n", DocumentPosition(index: 1, offset: 0), "   -    a\n   -    x\n   -    ___\n   -    b\n"),
        // Before one past the item's first block, they go into the item.
        ("- a\n\n  ***\n- b\n", "- x\n", DocumentPosition(index: 1, offset: 0), "- a\n\n  - x\n\n  ***\n- b\n"),
        // Other blocks go into the item there.
        ("- a\n- ***\n- b\n", "x\n", DocumentPosition(index: 1, offset: 0), "- a\n- x\n  ***\n- b\n"),
        // After a table or divider an item ends with, pasted items go after the item; next to more of it, into it.
        ("- ***\n- b\n", "- x\n", DocumentPosition(index: 0, offset: 1), "- ***\n- x\n- b\n"),
        ("1. a\n2. ***\n3. b\n", "1. x\n", DocumentPosition(index: 1, offset: 1), "1. a\n2. ***\n3. x\n4. b\n"),
        ("- a\n\n  | t |\n  | - |\n  | 1 |\n- b\n", "- x\n", DocumentPosition(index: 3, offset: 1),
         "- a\n\n  | t |\n  | - |\n  | 1 |\n\n- x\n\n- b\n"),
        ("- ***\n\n  more\n- b\n", "- x\n", DocumentPosition(index: 0, offset: 1), "- ***\n  - x\n\n  more\n- b\n"),
        // After nested items it ends, beside the innermost, as at the end of its text.
        ("1. a\n   - ***\n2. c\n", "- x\n", DocumentPosition(index: 1, offset: 1), "1. a\n   - ***\n   - x\n2. c\n"),
        // A list in a quote goes into the item, as other blocks do.
        ("- a\n- ***\n- b\n", "> - x\n", DocumentPosition(index: 1, offset: 0), "- a\n- > - x\n  ***\n- b\n"),
        ("- a\n- ***\n- b\n", "> - x\n", DocumentPosition(index: 1, offset: 1), "- a\n- ***\n  > - x\n- b\n"),
        // Items pasted after an item take its marker's width, so an item after them indented less than its text stays
        // beside them; one an empty item's marker can't reach stays beside it too.
        ("-   | t |\n    | - |\n    | 1 |\n   - boo\n", "- f\n", DocumentPosition(index: 2, offset: 1),
         "-   | t |\n    | - |\n    | 1 |\n-   f\n   - boo\n"),
        ("- a\n-   ***\n   - boo\n", "- f\n", DocumentPosition(index: 1, offset: 1), "- a\n-   ***\n-   f\n   - boo\n"),
        ("- a\n-   ***\n   -    boo\n", "- f\n", DocumentPosition(index: 1, offset: 1), "- a\n-   ***\n-   f\n   -    boo\n"),
        ("- a\n-   ***\n   - boo\n", "- x\n-\n", DocumentPosition(index: 1, offset: 1), "- a\n-   ***\n-   x\n  -\n   - boo\n"),
        // After a block no item ends with, pasted items joining a list after them take its first item's spacing, so an
        // item indented past their text stays beside them.
        ("***\n\n   - boo\n", "- f\n", DocumentPosition(index: 0, offset: 1), "***\n\n-    f\n\n   - boo\n"),
        ("***\n\n   -    boo\n", "- f\n", DocumentPosition(index: 0, offset: 1), "***\n\n   -    f\n\n   -    boo\n"),
        ("> ***\n>\n>   -    boo\n", "- f\n", DocumentPosition(index: 0, offset: 1), "> ***\n>\n>   -    f\n>\n>   -    boo\n"),
        ("| a |\n| - |\n| 1 |\n\n   -    boo\n", "- f\n", DocumentPosition(index: 2, offset: 1),
         "| a |\n| - |\n| 1 |\n\n   -    f\n\n   -    boo\n"),
        ("para\n\n   -    boo\n", "x\n\n- f\n  - g\n", DocumentPosition(index: 0, offset: 4), "parax\n\n   -    f\n        - g\n\n   -    boo\n"),
        ("***\n\n  10.  boo\n", "1. f\n", DocumentPosition(index: 0, offset: 1), "***\n\n1.    f\n\n2.    boo\n"),
        // Another list's items, which stay a list of their own, take their text past such an item's marker; pasted
        // after a narrow item, such an item's marker starts its line.
        ("***\n\n   -    boo\n", "* x\n", DocumentPosition(index: 0, offset: 1), "***\n\n*   x\n\n   -    boo\n"),
        ("***\n\n   -    boo\n", "1. x\n2. y\n", DocumentPosition(index: 0, offset: 1), "***\n\n1.  x\n2.  y\n\n   -    boo\n"),
        ("* a\n\n***\n", "   -    x\n", DocumentPosition(index: 1, offset: 0), "* a\n\n-    x\n\n***\n"),
        // Blocks pasted where code was after other code, not text, take its place on the line after it.
        ("- x\n  ```\n  code\n\npara\n\n- b\n", "---\n", DocumentPosition(index: 2, offset: 0), "- x\n  ```\n  code\n\n---\n\npara\n\n- b\n"),
        ("---\n\nx\n", "para\n", DocumentPosition(index: 0, offset: 1), "---\n\npara\n\nx\n"),
        // A task item starting with something other than a paragraph, or nested, shows its box as a line of its own in a
        // quote.
        ("> a\n", "para\n\n- [ ] \n  # h\n", DocumentPosition(index: 0, offset: 1), "> apara\n>\n> - [ ]\n>   # h\n"),
        ("> ***\n", "- [ ] a\n- [x] \n  - n\n", DocumentPosition(index: 0, offset: 0), "> - [ ] a\n> - [x]\n>   - n\n>\n> ***\n"),
        ("> a\n", "- [x] \n  ***\n", DocumentPosition(index: 0, offset: 1), "> a\n>\n> - [x]\n>   ***\n"),
        // A block of another kind pasted at the start of an item whose parent's marker sits alone above keeps that line.
        ("- [ ] \n  - [ ] d\n", "# h\n\npara\n", DocumentPosition(index: 0, offset: 0), "- [ ] \n  - [ ] \n    # h\n    parad\n"),
        // Before a task item's block after its nested list, a non-text paste stays in the item.
        ("- [ ] a\n  - n\n\n  p\n", "---\n\nq\n", DocumentPosition(index: 2, offset: 0), "- [ ] a\n  - n\n\n  ---\n\n  qp\n"),
        // Paragraphs pasted over code take a line of their own after a paragraph or table, and none of the code's indent.
        ("> q\n```\nc\n```\n", "b\n\nd\n", DocumentPosition(index: 1, offset: 0), "> q\n\nb\n\n```\ndc\n```\n"),
        ("| a |\n| - |\n| 1 |\n```\nc\n```\n", "b\n\nd\n", DocumentPosition(index: 3, offset: 0), "| a |\n| - |\n| 1 |\n\nb\n\n```\ndc\n```\n"),
        ("1. a\n\n       code\n", "p\n\nq\n", DocumentPosition(index: 1, offset: 0), "1. a\n\n   p\n\n       qcode\n")
    ])
    func pastedListsSaveAsTheViewShowsThem(source: String, pasted: String, position: DocumentPosition, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.paste(DocumentFragment(markdown: pasted), at: position)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Pasted at the start of an item's later block, the pasted items follow what the item already holds, and the rest
    /// of the item goes with the last of them.
    @Test
    func itemsPastedAtTheStartOfAnItemsLaterBlockTakeItsRest() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n  b\n\n  c\n- d\n"))
        document.paste(DocumentFragment(markdown: "- x\n- y\n"), at: DocumentPosition(index: 1, offset: 0))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- a\n\n- x\n\n- yb\n\n  c\n\n- d\n")
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Copies carry the numbers the file holds once saved, which an edit not yet saved leaves the written ones behind;
    /// a list no edit changed is copied as written.
    @Test
    func copiesTakeTheNumbersTheFileHoldsOnceSaved() {
        var deleted = MarkdownParser.parse(SourceBuffer("1. x\n2. a\n\npara\n"))
        deleted.delete(0..<1)
        deleted.duplicate(0..<2)
        #expect(written(deleted) == "1. a\n\npara\n\n1. a\n\npara\n")
        var split = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n\npara\n"))
        _ = split.split(at: DocumentPosition(index: 0, offset: 1))
        split.duplicate(2..<4)
        #expect(written(split) == "1. a\n2.\n3. b\n\npara\n\n3. b\n\npara\n")
        #expect(String(utf8: split.fragment(blocks: 2..<3).markdown) == "3. b\n")
        let selected = split.fragment(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 1))
        #expect(String(utf8: selected.markdown) == "2.\n3. b\n")
        // Counted past an empty paragraph Return twice left between items, which doesn't part the list.
        var gap = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n"))
        _ = gap.split(at: DocumentPosition(index: 0, offset: 1))
        _ = gap.exitContainer(at: 1)
        #expect(String(utf8: gap.fragment(blocks: 2..<3).markdown) == "2. b\n")
        // A list no edit changed, numbered oddly or repeating one number, is copied as written; an edited one repeating
        // its start goes on repeating it.
        let odd = MarkdownParser.parse(SourceBuffer("3. n\n9. m\n12. o\n"))
        #expect(String(utf8: odd.fragment(blocks: 1..<3).markdown) == "9. m\n12. o\n")
        var repeating = MarkdownParser.parse(SourceBuffer("1. a\n1. b\n1. c\n"))
        #expect(String(utf8: repeating.fragment(blocks: 1..<2).markdown) == "1. b\n")
        repeating.delete(2..<3)
        #expect(String(utf8: repeating.fragment(blocks: 1..<2).markdown) == "1. b\n")
        // A number gaining a digit indents the item's later lines one more column.
        let nine = (1...8).map { "\($0). \(Character(UnicodeScalar(96 + $0)!))\n" }.joined() + "9. i\n\n   more\n"
        var widened = MarkdownParser.parse(SourceBuffer(nine))
        _ = widened.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(String(utf8: widened.fragment(blocks: 9..<11).markdown) == "10. i\n\n    more\n")
        // One repeating its start only in part, after the item copied or before it, counts on, as its save does.
        var mixed = MarkdownParser.parse(SourceBuffer("1. a\n1. b\n2. c\n3. d\n"))
        mixed.delete(3..<4)
        #expect(String(utf8: mixed.fragment(blocks: 1..<2).markdown) == "2. b\n")
        var late = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n1. c\n4. d\n"))
        late.delete(3..<4)
        #expect(String(utf8: late.fragment(blocks: 2..<3).markdown) == "3. c\n")
        // An edit to another list leaves this one as written.
        var other = MarkdownParser.parse(SourceBuffer("1. x\n2. y\n\npara\n\n3. n\n9. m\n"))
        other.delete(0..<1)
        #expect(String(utf8: other.fragment(blocks: 3..<4).markdown) == "9. m\n")
    }

    /// Task items pasted into a quote show their box as text, once per item (an item's later blocks don't repeat it),
    /// and the caret lands after the pasted text, past the box (all an empty task item shows).
    @Test(arguments: [
        ("- [ ] t\n- [x] u\n", "> at\n>\n> - [x] u\n", DocumentPosition(index: 1, offset: 5)),
        ("- a\n- [ ] \n", "> aa\n>\n> - [ ]\n", DocumentPosition(index: 1, offset: 3)),
        ("x\n\n- [x] a\n\n  b\n", "> ax\n>\n> - [x] a\n>\n>   b\n", DocumentPosition(index: 2, offset: 1))
    ])
    func pastingTasksIntoAQuoteEndsAfterTheirText(pasted: String, expected: String, end: DocumentPosition) {
        var document = MarkdownParser.parse(SourceBuffer("> a\n"))
        #expect(document.paste(DocumentFragment(markdown: pasted), at: DocumentPosition(index: 0, offset: 1)) == end)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Text pasted into an item whose marker would nest it in an empty item above respaces the whole item, not only the
    /// pasted part: its later blocks, written where they were, would read at the old column (indented code and HTML
    /// gaining spaces).
    @Test(arguments: [
        ("-\n\n   1.   a\n\n        b\n\n            code\n", 0, "-\n\n1.    za\n\n      b\n\n          code\n"),
        ("-\n\n   1.   a\n\n        b\n\n            code\n", 1, "-\n\n1.    az\n\n      b\n\n          code\n"),
        ("-\n\n  *    a\n\n       b\n\n           code\n", 0, "-\n\n*    za\n\n     b\n\n         code\n"),
        ("-\n\n   1.   a\n\n        b\n\n        <div>\n        x\n        </div>\n", 0,
         "-\n\n1.    za\n\n      b\n\n      <div>\n      x\n      </div>\n"),
        // The list's later items, not pasted into, stay as written.
        ("-\n\n   1.   a\n\n        b\n\n   2.   c\n\n            code\n", 0, "-\n\n1.    za\n\n      b\n\n   2.   c\n\n            code\n")
    ])
    func textPastedIntoAnItemRespacesAllOfIt(source: String, offset: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.paste(DocumentFragment(markdown: "z\n"), at: DocumentPosition(index: 1, offset: offset))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        let columns = { (document: MarkdownDocument) in document.leaves.map { $0.containers.frames.compactMap { $0.listItem?.contentIndent } } }
        #expect(columns(serialized.document) == columns(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// A pasted item that an item after it would nest in takes spaces past that item's marker in all its blocks: an
    /// emptied paragraph at its end too, which a later edit writes at the item's column.
    @Test
    func aPastedItemRespacedBeforeAnItemTakesItsEmptiedParagraphAlong() {
        var source = MarkdownParser.parse(SourceBuffer("x\n\n- q\n\n  r\n"))
        _ = source.replaceText(in: 0..<1, ofLeaf: 2, with: "")
        var document = MarkdownParser.parse(SourceBuffer("p\n\n   *    c\n"))
        let copied = source.fragment(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 2, offset: 0))
        document.paste(copied, at: DocumentPosition(index: 0, offset: 1))
        var saved = MarkdownSerializer.serialize(document).document
        _ = saved.replaceText(in: 0..<0, ofLeaf: 2, with: "y")
        let serialized = MarkdownSerializer.serialize(saved)
        #expect(String(utf8: serialized.bytes) == "px\n\n-   q\n\n    y\n\n   *    c\n")
        #expect(!serialized.isReparsed)
    }

    /// An item pasted into an empty paragraph mid-item becomes the outer list's next item, taking the rest of the item
    /// with it: a nested item there that a block now parts from its list's earlier items starts a list of its own.
    @Test
    func aNestedItemTheRestCarriesStartsAListOfItsOwn() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  1. x\n  2. y\n- b\n"))
        let split = document.split(at: DocumentPosition(index: 1, offset: 1))
        #expect(split == 2 && document.exitContainer(at: 2))
        document.paste(document.fragment(blocks: 1..<2), at: DocumentPosition(index: 2, offset: 0))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- a\n  1. x\n- x\n  1. y\n- b\n")
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// An item copied as it was, whose marker's indent would nest it under the changed item before it (here made
    /// narrower), gets its marker afresh.
    @Test
    func anItemWhoseIndentWouldNestItGetsItsMarkerAfresh() {
        var document = MarkdownParser.parse(SourceBuffer("-   a\n   - b\n"))
        let untouched = document.leaves[1].containers
        guard case .listItem(var narrow) = document.leaves[0].containers.frames.first else {
            Issue.record("No item")
            return
        }
        narrow.contentIndent = 2
        document.setContainers(at: 0, ContainerPath([.listItem(narrow)]))
        _ = document.replaceText(in: 0..<1, ofLeaf: 0, with: "x")
        #expect(document.leaves[1].containers === untouched)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- x\n-    b\n")
        #expect(!serialized.isReparsed)
    }

    /// Items pasted after a divider an item ends with, in a list repeating one number, repeat it too, read from the list
    /// where it is, however far down the document.
    @Test
    func itemsPastedAfterABlockInARepeatingListRepeatItsNumber() {
        var document = MarkdownParser.parse(SourceBuffer(String(repeating: "p\n\n", count: 70) + "1. a\n1. ***\n1. b\n"))
        document.paste(DocumentFragment(markdown: "1. x\n"), at: DocumentPosition(index: 71, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasSuffix("p\n\n1. a\n1. ***\n1. x\n1. b\n"))
        #expect(!serialized.isReparsed)
    }

    /// An item whose marker sits on a line of its own before its text keeps its bytes after the item before it changes:
    /// that line places it, whatever the indent of the text under it.
    @Test(arguments: [
        ("- [x] done\n-\n  next\n", "- [x] zdone\n-\n  next\n"),
        ("1. a\n2. [ ] \n   - [ ] x\n", "1. za\n2. [ ] \n   - [ ] x\n")
    ])
    func anItemWhoseMarkerSitsOnALineOfItsOwnKeepsIt(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.replaceText(in: 0..<0, ofLeaf: 0, with: "z")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Items pasted after a table or divider an item ends with go after the empty paragraph Return left in the item.
    @Test(arguments: [
        ("- ***\n- b\n", 0, "- ***\n\n- x\n- b\n"),
        ("- a\n  - ***\n- b\n", 1, "- a\n  - ***\n\n  - x\n- b\n"),
        ("- | a |\n  | --- |\n  | 1 |\n- b\n", 2, "- | a |\n  | --- |\n  | 1 |\n\n\n- x\n- b\n")
    ])
    func itemsPastedAfterABlockAnItemEndsWithFollowItsEmptyParagraph(source: String, block: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.insertParagraph(after: block)
        document.paste(DocumentFragment(markdown: "- x\n"), at: DocumentPosition(index: block, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// A long list after a pasted one keeps its items: the pasted ones join it, past an empty paragraph Return twice
    /// left before them.
    @Test
    func aListPastedAfterAnEmptyParagraphJoinsTheListAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("q\n\n- a\n-\tb\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.split(at: DocumentPosition(index: 1, offset: 0))
        let ids = (3..<5).map { document.leaves[$0].containers }
        document.paste(DocumentFragment(markdown: "- p\n"), at: DocumentPosition(index: 2, offset: 0))
        #expect((3..<5).map { document.leaves[$0].containers } == ids)
        #expect(document.leaves[2].containers.listItem?.listID == document.leaves[3].containers.listItem?.listID)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasSuffix("- a\n-\tb\n"))
        #expect(!serialized.isReparsed)
    }

    /// A long list after a pasted one keeps its items: the pasted ones join it.
    @Test
    func aListPastedBeforeAnotherJoinsIt() {
        var document = MarkdownParser.parse(SourceBuffer("para\n\n- a\n- b\n"))
        let ids = (1..<3).map { document.leaves[$0].containers }
        document.paste(DocumentFragment(markdown: "x\n\n- p\n"), at: DocumentPosition(index: 0, offset: 4))
        #expect(written(document) == "parax\n\n- p\n\n- a\n- b\n")
        #expect((2..<4).map { document.leaves[$0].containers } == ids)
        #expect(document.leaves[1].containers.listItem?.listID == document.leaves[2].containers.listItem?.listID)
    }

    /// Lists that join repeat a number either one repeats.
    @Test
    func joinedListsKeepANumberEitherRepeats() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n\npara\n\n1. c\n1. d\n"))
        document.delete(1..<2)
        #expect(written(document) == "1. a\n\n1. c\n1. d\n")
        // A number the later list repeats from another start counts on.
        var other = MarkdownParser.parse(SourceBuffer("1. a\n\npara\n\n3. c\n3. d\n"))
        other.delete(1..<2)
        #expect(written(other) == "1. a\n\n2. c\n3. d\n")
    }

    /// ⌘D on the first item of a list repeating one number goes on repeating it.
    @Test
    func duplicatingTheFirstItemOfARepeatingListRepeatsItsNumber() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n1. b\n1. c\n"))
        document.duplicate(0..<1)
        #expect(written(document) == "1. a\n1. a\n1. b\n1. c\n")
    }

    /// The rest of a list that pasted blocks part from its earlier items, past an empty paragraph, starts a list of its own.
    @Test
    func pastedBlocksPartAListRunningOnPastAnEmptyParagraph() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        document.insert([(.paragraph, .inline(InlineContent(text: "x")))], at: 1, containers: .root)
        document.settleLists(aroundPasted: 1..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// A copy placed past items that an empty paragraph (Return twice) leaves the rest of their list after parts that
    /// rest from them, which joins the copies' list where it meets it.
    @Test
    func copiesPastAnEmptyParagraphPartTheListAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("1) z\n\n1. a\n2. b\n"))
        _ = document.split(at: DocumentPosition(index: 1, offset: 1))
        _ = document.exitContainer(at: 2)
        document.duplicate(0..<2)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Replace emptying the paragraph that parts two lists joins them, emphasis or a blank kept between runs left
    /// aside, and filling an empty one between items parts them; a paragraph of `<br>`s kept from the file, of a
    /// blank written as an entity, or opening a quote (whose `>` it writes) parts lists like any text.
    @Test
    func replacingAParagraphBetweenItemsSettlesTheirLists() {
        var joined = MarkdownParser.parse(SourceBuffer("- a\n\npara\n\n- b\n"))
        _ = joined.replaceText(in: 0..<4, ofLeaf: 1, with: "")
        #expect(joined.leaves[0].containers.listItem?.listID == joined.leaves[2].containers.listItem?.listID)
        var parted = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = parted.split(at: DocumentPosition(index: 0, offset: 1))
        _ = parted.exitContainer(at: 1)
        _ = parted.replaceText(in: 0..<0, ofLeaf: 1, with: "x")
        #expect(parted.leaves[0].containers.listItem?.listID != parted.leaves[2].containers.listItem?.listID)
        let blanks: [(String, [(Range<Int>, String)])] = [
            ("*x*", [(0..<1, " ")]),
            ("x\ny", [(2..<3, ""), (0..<1, "")]),
            ("*x* *y*", [(2..<3, ""), (0..<1, "")]),
            ("[x](u) [y](v)", [(2..<3, ""), (0..<1, "")])
        ]
        for (source, replacements) in blanks {
            // Down to a blank under emphasis, or one kept from the file between runs: written as nothing.
            var blank = MarkdownParser.parse(SourceBuffer("- a\n\n\(source)\n\n- b\n"))
            for (range, text) in replacements {
                _ = blank.replaceText(in: range, ofLeaf: 1, with: text)
            }
            #expect(blank.leaves[0].containers.listItem?.listID == blank.leaves[2].containers.listItem?.listID, "\(source)")
            let saved = MarkdownSerializer.serialize(blank)
            #expect(!saved.isReparsed && String(utf8: saved.bytes) == "- a\n\n\n\n- b\n", "\(source)")
        }
        var breaks = MarkdownParser.parse(SourceBuffer("- a\n\npara\n\n<br><br>\n\n- b\n"))
        breaks.delete(1..<2)
        #expect(breaks.leaves[0].containers.listItem?.listID != breaks.leaves[2].containers.listItem?.listID)
        var entity = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = entity.split(at: DocumentPosition(index: 0, offset: 1))
        _ = entity.exitContainer(at: 1)
        entity.paste(DocumentFragment(markdown: "&#32;\n"), at: DocumentPosition(index: 1, offset: 0))
        #expect(entity.leaves[0].containers.listItem?.listID != entity.leaves[2].containers.listItem?.listID)
        var quoted = MarkdownParser.parse(SourceBuffer("- a\n\n> x\n\n- b\n"))
        _ = quoted.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(quoted.leaves[0].containers.listItem?.listID != quoted.leaves[2].containers.listItem?.listID)
        for document in [joined, parted, breaks, entity, quoted] {
            let serialized = MarkdownSerializer.serialize(document)
            #expect(!serialized.isReparsed)
            #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
        }
    }

    /// Items joining a list count on from its last, their text indented past a marker that grows a digit.
    @Test
    func itemsJoiningAListPastNineKeepTheirText() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3. c\n4. d\n5. e\n6. f\n7. g\n8. h\n9. i\n\n   more\n"))
        document.duplicate(8..<10)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasSuffix("9. i\n\n   more\n\n10. i\n\n    more\n"))
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Lists joined count on from the earlier one's numbers, and a list repeating a number other than its start (its
    /// first item deleted) is renumbered, since Markdown would read it as starting at that number.
    @Test
    func aListRepeatingANumberItDoesntStartAtIsRenumbered() {
        var document = MarkdownParser.parse(SourceBuffer("1. x\n2. a\n\npara\n\n2. b\n"))
        document.delete(0..<1)
        _ = document.replaceText(in: 0..<4, ofLeaf: 1, with: "")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "1. a\n\n\n\n2. b\n")
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))

        var repeating = MarkdownParser.parse(SourceBuffer("1. x\n2. a\n2. b\n"))
        repeating.delete(0..<1)
        let written = MarkdownSerializer.serialize(repeating)
        #expect(String(utf8: written.bytes) == "1. a\n2. b\n")
        #expect(Self.lists(of: repeating) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: written.bytes))))
    }
}
