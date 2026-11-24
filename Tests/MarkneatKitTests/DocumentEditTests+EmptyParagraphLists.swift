import Foundation
import Testing

@testable import MarkneatKit

/// Backspace, Return, and typing around the empty paragraph Return twice leaves in a list or quote, which writes nothing:
/// the lists on either side stay as the file reads them, cut where a block writes something between them and joined
/// where none does; and text typed into an empty paragraph leaves the block after it as the file holds it, apart.
extension DocumentEditTests {
    /// Backspace at the start of an item past the empty paragraph Return twice leaves takes the item out of its list
    /// (there's no item right before it to join), and its blocks part the list: the items after them are a list of
    /// their own, counting on, as the file reads them.
    @Test(arguments: [
        ("1. a\n2. b\n3. c\n", "1. a\n\n\n\nb\n\n2. c\n"),
        ("- a\n- b\n- c\n", "- a\n\n\n\nb\n\n- c\n"),
        ("1. a\n2. b\n   - x\n3. c\n", "1. a\n\n\n\nb\n\n- x\n\n2. c\n")
    ])
    func backspaceAtAnItemsStartPastAnEmptyParagraphPartsItsList(markdown: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        let unwrapped = document.unwrapStart(at: 2)
        #expect(unwrapped)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        let last = document.leaves.count - 1
        // An ordered list's items after it count on from `a`.
        #expect(document.shownNumber(ofItemAt: 0, around: last) == (markdown.hasPrefix("1.") ? 2 : nil))
        #expect(document.leaves[0].containers.listItem?.listID != document.leaves[last].containers.listItem?.listID)
    }

    /// An emptied item taken out of its list that way leaves an empty paragraph, which writes nothing: the list around
    /// it still reads as one, and stays one.
    @Test
    func backspaceAtAnEmptyItemsStartPastAnEmptyParagraphKeepsItsListWhole() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3. c\n"))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        let unwrapped = document.unwrapStart(at: 2)
        #expect(unwrapped)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "1. a\n\n\n\n\n\n2. c\n")
        #expect(!serialized.isReparsed)
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[3].containers.listItem?.listID)
        #expect(document.shownNumber(ofItemAt: 0, around: 3) == 2)
    }

    /// An emptied item holding a list, taken out of its list that way, leaves its list beside the one before, past
    /// blocks that write nothing, where the two read as one: its items count on from that list's (as for ⇧Tab).
    @Test(arguments: [
        // Past the empty paragraph Return twice leaves, the nested list taking in the items after it.
        ("1. a\n2. b\n   1. x\n3. c\n", "1. a\n\n\n\n\n\n2. x\n3. c\n"),
        ("- a\n- b\n  - x\n- c\n", "- a\n\n\n\n\n\n- x\n- c\n"),
        // The first item of a list after another, straight from the file.
        ("1. m\n\n- b\n  1. x\n", "1. m\n\n\n\n2. x\n")
    ])
    func backspaceAtAnEmptiedItemsStartJoinsTheListItHeldToTheOneBefore(markdown: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        var lifted = 1
        if document.leaves[0].containers.listItem?.listID == document.leaves[1].containers.listItem?.listID {
            _ = document.split(at: DocumentPosition(index: 0, offset: 1))
            _ = document.exitContainer(at: 1)
            lifted = 2
        }
        let unwrapped = document.unwrapStart(at: lifted)
        #expect(unwrapped)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        let last = document.leaves.count - 1
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[last].containers.listItem?.listID)
    }

    /// An empty paragraph a save kept, which writes nothing, given text: the block after it is under that text now, and
    /// is written to follow it, as a list starting past 1, which can't interrupt a paragraph, needs a blank line between
    /// them; whatever comes first (a space shows nothing yet, which a later key's text then follows).
    @Test(arguments: [["z"], [" ", "z"]])
    func textTypedIntoAnEmptyParagraphASaveKeptSeparatesTheBlockAfterIt(keys: [String]) {
        var document = MarkdownParser.parse(SourceBuffer("1. p\n   1. a0\n   2. b\n   3. c0\n"))
        // Return twice after `b`, then after `a0`, and Backspace at `b`: `c0` starts a list numbered on, at 2.
        _ = document.split(at: DocumentPosition(index: 2, offset: 1))
        _ = document.exitContainer(at: 3)
        _ = document.split(at: DocumentPosition(index: 1, offset: 2))
        _ = document.exitContainer(at: 2)
        let unwrapped = document.unwrapStart(at: 3)
        #expect(unwrapped)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "1. p\n   1. a0\n\n\n\n   b\n\n\n   2. c0\n")
        #expect(!saved.isReparsed)
        document = saved.document
        for (offset, key) in keys.enumerated() {
            let typed = document.replaceText(in: offset..<offset, ofLeaf: 4, with: key)
            #expect(typed)
        }
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasSuffix("   z\n\n   2. c0\n"))
        #expect(!serialized.isReparsed)
    }

    /// An empty item right under an empty paragraph a save kept, given text, can't interrupt it either: a blank line
    /// goes between them.
    @Test
    func textTypedIntoAnEmptyParagraphASaveKeptSeparatesAnEmptyItemAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("- p\n  - a0\n  - c\n"))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 2, with: "")
        #expect(emptied)
        _ = document.split(at: DocumentPosition(index: 1, offset: 2))
        _ = document.exitContainer(at: 2)
        document = MarkdownSerializer.serialize(document).document
        let typed = document.replaceText(in: 0..<0, ofLeaf: 2, with: "z")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- p\n  - a0\n\n  z\n\n  -\n")
        #expect(!serialized.isReparsed)

        // Cut into a list of its own past the empty paragraph (Backspace at `b` past another), saved, then typed above.
        var cut = MarkdownParser.parse(SourceBuffer("- p\n  - a0\n  - b\n  - c\n"))
        let emptiedC = cut.replaceText(in: 0..<1, ofLeaf: 3, with: "")
        #expect(emptiedC)
        _ = cut.split(at: DocumentPosition(index: 2, offset: 1))
        _ = cut.exitContainer(at: 3)
        _ = cut.split(at: DocumentPosition(index: 1, offset: 2))
        _ = cut.exitContainer(at: 2)
        let unwrapped = cut.unwrapStart(at: 3)
        #expect(unwrapped)
        let saved = MarkdownSerializer.serialize(cut)
        #expect(!saved.isReparsed)
        cut = saved.document
        let typedAbove = cut.replaceText(in: 0..<0, ofLeaf: 4, with: "z")
        #expect(typedAbove)
        let written = MarkdownSerializer.serialize(cut)
        #expect(String(utf8: written.bytes) == "- p\n  - a0\n\n\n\n  b\n\n  z\n\n  -\n")
        #expect(!written.isReparsed)
    }

    /// Text typed into a paragraph that writes something yet shows nothing (an anchor) leaves the block right after it
    /// as the file has it, with no blank line between.
    @Test(arguments: [
        ("<a name=\"x\"></a>\n## H\n", "x<a name=\"x\"></a>\n## H\n"),
        ("- <a name=\"x\"></a>\n  - nested\n", "- x<a name=\"x\"></a>\n  - nested\n"),
        ("> <a name=\"x\"></a>\n>- b\n", "> x<a name=\"x\"></a>\n>- b\n"),
        ("> <a name=\"x\"></a>\n>***\n", "> x<a name=\"x\"></a>\n>***\n")
    ])
    func textTypedIntoAParagraphShowingNothingLeavesTheBlockAfterIt(markdown: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let typed = document.replaceText(in: 0..<0, ofLeaf: 0, with: "x")
        #expect(typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Text typed into a paragraph emptied and saved (a space alone, or a word) leaves the block right after it as the
    /// file has it, spelled as it was, with no blank line between: it reads the same under text.
    @Test(arguments: [
        ("# T\n\nRun:\n```\ncmd\n```\n", 1, "# T\n\nz\n```\ncmd\n```\n"),
        ("intro\n- b\n", 0, "z\n- b\n"),
        ("> intro\n> 1. b\n", 0, "> z\n> 1. b\n"),
        ("> Run:\n>```\n>cmd\n>```\n", 0, "> z\n>```\n>cmd\n>```\n"),
        // The paragraph typed in is written afresh (it was saved as a blank line), the fence after it as it was.
        ("- Step\n\n\tRun:\n\t```\n\tcmd\n\t```\n", 1, "- Step\n\n  z\n\t```\n\tcmd\n\t```\n"),
        ("> Text\n>| x | y |\n>|---|---|\n", 0, "> z\n>| x | y |\n>|---|---|\n"),
        // Items that interrupt a paragraph as written, whose first lines stay spelled as they were.
        ("intro\n01. b\n02. c\n", 0, "z\n01. b\n02. c\n"),
        ("intro\n-\t```\n\tcmd\n\t```\n", 0, "z\n-\t```\n\tcmd\n\t```\n"),
        ("intro\n- ***\n", 0, "z\n- ***\n"),
        (">intro\n>- b\n", 0, "> z\n>- b\n")
    ])
    func textTypedIntoAnEmptiedParagraphAfterASaveLeavesTheBlockAfterIt(markdown: String, leaf: Int, expected: String) {
        for text in [" ", "z"] {
            var document = MarkdownParser.parse(SourceBuffer(markdown))
            let length = document.leaves[leaf].summary.displayLength
            let cleared = document.replaceText(in: 0..<length, ofLeaf: leaf, with: "")
            #expect(cleared)
            let saved = MarkdownSerializer.serialize(document)
            document = saved.document
            let typed = document.replaceText(in: 0..<0, ofLeaf: leaf, with: text)
            #expect(typed)
            let serialized = MarkdownSerializer.serialize(document)
            // A space alone shows nothing, written as the emptied paragraph was.
            #expect(String(utf8: serialized.bytes) == (text == "z" ? expected : String(utf8: saved.bytes)))
            #expect(!serialized.isReparsed)
        }
    }

    /// Return in an empty paragraph in a quote cuts the quote in two, and a list running on past it too, past the empty
    /// paragraphs after it, which open the quote's second half writing only its `>`.
    @Test
    func returnInAnEmptyParagraphInAQuoteCutsTheListPastEmptyParagraphs() {
        var document = MarkdownParser.parse(SourceBuffer("> 1. a0\n> 2. b\n> 3. c0\n"))
        // Return twice after `b`, `b` emptied, Return twice after `a0`, Backspace at `b`: an empty paragraph in the
        // quote, the list running on past it.
        _ = document.split(at: DocumentPosition(index: 1, offset: 1))
        _ = document.exitContainer(at: 2)
        _ = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        _ = document.split(at: DocumentPosition(index: 0, offset: 2))
        _ = document.exitContainer(at: 1)
        let unwrapped = document.unwrapStart(at: 2)
        #expect(unwrapped)
        let exited = document.exitContainer(at: 2)
        #expect(exited)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "> 1. a0\n>\n>\n\n\n\n>\n>\n> 2. c0\n")
        #expect(!serialized.isReparsed)
        let last = document.leaves.count - 1
        #expect(document.leaves[0].containers.listItem?.listID != document.leaves[last].containers.listItem?.listID)
        #expect(document.shownNumber(ofItemAt: 1, around: last) == 2)
    }

    /// Backspace at the start of an emptied item holding a list, after another item, joins it to that item as a block
    /// that writes nothing: the list it held meets the one ending the item before, and reads as more of it.
    @Test(arguments: [
        ("1. a\n   1. x\n2. b\n   1. m\n", 2),
        ("- a\n  - x\n- b\n  - m\n", nil)
    ] as [(String, Int?)])
    func backspaceAtAnEmptiedItemsStartAfterAnItemJoinsTheListsItEndsBetween(markdown: String, number: Int?) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 2, with: "")
        #expect(emptied)
        let unwrapped = document.unwrapStart(at: 2)
        #expect(unwrapped)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(document.leaves[1].containers.listItem?.listID == document.leaves[3].containers.listItem?.listID)
        #expect(document.shownNumber(ofItemAt: 1, around: 3) == number)
    }

    /// Return in an empty heading between two lists leaves empty paragraphs, which write nothing: lists on either side
    /// that read as one become one, numbered on.
    @Test
    func returnInAnEmptyHeadingBetweenListsJoinsThem() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n\n##\n\n2. d\n"))
        _ = document.split(at: DocumentPosition(index: 1, offset: 0))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "1. a\n\n\n\n\n\n2. d\n")
        #expect(!serialized.isReparsed)
        let last = document.leaves.count - 1
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[last].containers.listItem?.listID)
        #expect(document.shownNumber(ofItemAt: 0, around: last) == 2)
    }

    /// The empty paragraph Return in an empty heading leaves, right under a paragraph's line (or an item's text) or
    /// right over a block of its item, gets separators of its own: text typed into it, before a save or after one,
    /// stays a paragraph of its own.
    @Test(arguments: [
        ("para\n##\n", 1), ("1. a\n   ##\n2. b\n", 1), ("> q\n> ##\n", 1),
        ("1. a\n   ##\n   more\n2. b\n", 1), ("1. ##\n   text\n2. b\n", 0)
    ])
    func textTypedWhereAnEmptyHeadingWasStaysItsOwnParagraph(markdown: String, heading: Int) {
        for saving in [false, true] {
            var document = MarkdownParser.parse(SourceBuffer(markdown))
            _ = document.split(at: DocumentPosition(index: heading, offset: 0))
            if saving {
                document = MarkdownSerializer.serialize(document).document
            }
            let typed = document.replaceText(in: 0..<0, ofLeaf: heading, with: "z")
            #expect(typed)
            let serialized = MarkdownSerializer.serialize(document)
            #expect(!serialized.isReparsed, "\(String(utf8: serialized.bytes).debugDescription)")
            let reread = MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))
            #expect(reread.leaves.indices.contains { PlainTextProjection.text(of: reread.content(at: $0)) == "z" })
        }
    }
}
