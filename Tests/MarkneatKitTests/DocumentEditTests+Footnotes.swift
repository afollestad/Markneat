import Foundation
import Testing

@testable import MarkneatKit

/// The footnote labels defined follow edits to definition leaves, and a save writing them reads them back the same, so
/// it doesn't parse the file again.
extension DocumentEditTests {
    private static let notes = "See [^a] and [^b].\n\n[^a]: First note.\n[^b]: Second note.\n"

    /// A label typed over, a definition's `[^…]:` broken, a definition added, and the block left unfinished each give the
    /// labels the file then reads; a definition's opening typed into what one says (not at a line's start) adds none.
    @Test(arguments: [
        ("[^b]", "[^c]", ["^a", "^c"]),
        ("[^b]:", "[^b]", ["^a"]),
        ("[^a]: First", "[^a]: [^z]: First", ["^a", "^b"]),
        ("Second note.", "Second note.\n[^d]: Third.", ["^a", "^b", "^d"]),
        // Left unfinished, the block reads as a paragraph, which defines nothing on any line.
        ("[^a]: First", "x[^a]: First", [])
    ])
    func aDefinitionEditedChangesTheLabels(old: String, new: String, labels: [String]) throws {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes))
        let text = document.content(at: 1).asText
        let range = try #require(text.range(of: old))
        let start = text.utf16.distance(from: text.startIndex, to: range.lowerBound)
        let replaced = document.replaceText(in: start..<(start + old.utf16.count), ofLeaf: 1, with: new)
        #expect(replaced)
        #expect(document.references.footnotes == Set(labels))
        expectSavedWithoutReparsing(document)
    }

    /// A note whose first line no longer opens one defines nothing, as the file reads it, though a label then runs on to
    /// the next line's `]:`. (The block is a paragraph in the file, so the save reads it again.)
    @Test
    func aNoteOpenedOnlyPastItsFirstLineDefinesNothing() {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes))
        let replaced = document.replaceText(in: 3..<4, ofLeaf: 1, with: "")
        #expect(replaced)
        #expect(document.references.footnotes.isEmpty)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: MarkdownSerializer.serialize(document).bytes)).references.footnotes.isEmpty)
    }

    /// What a footnote says changes no label, so typing it reads no definition again, and its save reads none back
    /// otherwise; typing in its label does read them.
    @Test
    func typingWhatANoteSaysKeepsTheLabels() {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes))
        document.readingDefinitionsOnce { document in
            let typed = document.replaceText(in: 6..<11, ofLeaf: 1, with: "Revised")
            #expect(typed)
            #expect(!document.linksStale && !document.footnotesStale)
            let relabelled = document.replaceText(in: 2..<3, ofLeaf: 1, with: "c")
            #expect(relabelled)
            #expect(!document.linksStale && document.footnotesStale)
        }
        #expect(document.references.footnotes == ["^b", "^c"])
        expectSavedWithoutReparsing(document)
    }

    /// A note relabelled among edits whose definitions are read once, past them all, is read then though a later edit
    /// in a link's definition changed no footnote; typing in a link's definition alone leaves the labels defined.
    @Test
    func footnotesEditedAmongLinkEditsAreReadOnce() {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes + "\n[x]: /u\n"))
        document.readingDefinitionsOnce { document in
            let relabelled = document.replaceText(in: 2..<3, ofLeaf: 1, with: "c")
            let retyped = document.replaceText(in: 5..<7, ofLeaf: 2, with: "/v")
            #expect(relabelled && retyped)
        }
        #expect(document.references.footnotes == ["^c", "^b"])
        #expect(document.references.definition(for: "x")?.destination == "/v")
        // The other way round: the link's definition is read though a later edit changed only a note's label.
        document.readingDefinitionsOnce { document in
            let retyped = document.replaceText(in: 5..<7, ofLeaf: 2, with: "/t")
            let relabelled = document.replaceText(in: 2..<3, ofLeaf: 1, with: "d")
            #expect(retyped && relabelled)
        }
        #expect(document.references.footnotes == ["^d", "^b"])
        #expect(document.references.definition(for: "x")?.destination == "/t")
        let retyped = document.replaceText(in: 5..<7, ofLeaf: 2, with: "/w")
        #expect(retyped)
        #expect(document.references.footnotes == ["^d", "^b"])
        expectSavedWithoutReparsing(document)
    }

    /// Typing in a link's label leaves untouched the blocks naming it, a paragraph and a finished note alike: only an
    /// unfinished definition is read again as a paragraph.
    @Test
    func typingInALinksLabelLeavesWhatNamesItUntouched() {
        var document = MarkdownParser.parse(SourceBuffer("[foo]: /url\n\nSee [foo] here.[^a]\n\n[^a]: A note on [foo].\n"))
        let typed = document.replaceText(in: 4..<4, ofLeaf: 0, with: "d")
        #expect(typed)
        #expect(!document.leaves[1].isDirty && !document.leaves[2].isDirty)
        #expect(document.references.footnotes == ["^a"])
        expectSavedWithoutReparsing(document)
    }

    /// A note's label coming to be defined leaves alone a saved, unfinished definition citing it, whose `[^x]` reads
    /// the same in the file either way; a link's label does not (`MarkdownSerializerTests+RawSource.swift`).
    @Test(arguments: [("[^a]: note", "[^a] note [^x] here"), ("[q]: /u \"title\"", "[q]: /u \"ti [^x]")])
    func aNoteDefinedLeavesAnUnfinishedDefinitionCitingItUntouched(_ definition: String, _ unfinished: String) {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n\(definition)\n\nMid.\n\n[^y]: other\n"))
        document.replaceContent(at: 1, with: .text(unfinished))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        document = saved.document
        let relabelled = document.replaceText(in: 2..<3, ofLeaf: 3, with: "x")
        #expect(relabelled)
        #expect(document.references.definesFootnote("x"))
        #expect(!document.leaves[1].isDirty)
    }

    /// A link's label written so it normalizes as a footnote's key does (`[ ^x]`) is a link's all the same: one coming
    /// to be defined has a saved, unfinished definition citing it read again, as the file now reads a link there.
    @Test
    func aLinksLabelReadingAsANotesIsALinksStill() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[q]: /u \"title\"\n\nA.\n\n[baz]: /z\n"))
        document.replaceContent(at: 1, with: .text("[q]: /u \"ti [^x]"))
        var saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        document = saved.document
        document.replaceContent(at: 3, with: .text("[ ^x]: /z"))
        #expect(document.leaves[1].isDirty)
        saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(saved.document.leaves[1].kind == .paragraph)
    }

    /// An unfinished definition citing a note the document defines is read again as it's saved: the file reads its
    /// `[^x]` as the note's marker, which the save check finds as it finds a label a link's definition defines. A link
    /// then coming to be defined under the note's key (`[ ^x]`) leaves every block measured as the file reads.
    @Test
    func anUnfinishedDefinitionCitingANoteIsReadAgain() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[q]: /u \"title\"\n\nA.\n\n[^x]: A note.\n"))
        document.replaceContent(at: 1, with: .text("[q]: /u \"ti [^x]"))
        let saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(saved.document.leaves[1].kind == .paragraph)
        #expect(MarkdownSerializer.serialize(saved.document).bytes == saved.bytes)
        document = saved.document
        document.insert([(kind: .raw(.referenceDefinition), content: .text("[ ^x]: /z"))], at: 2, containers: .root)
        #expect(document.references.definition(for: "^x") != nil)
        let linked = MarkdownSerializer.serialize(document)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: linked.bytes))
        #expect(linked.document.leaves.map(\.summary) == reread.leaves.map(\.summary))
        for index in reread.leaves.indices {
            let shown = PlainTextProjection.text(of: reread.content(at: index))
            #expect(reread.leaves[index].summary.displayLength == shown.utf16.count, "leaf \(index)")
        }
    }

    /// A note's label changed leaves untouched blocks measured as parsing the file measures them, though a link's label
    /// reads as that note's key (`[ ^x]`) and the blocks link through it.
    @Test
    func aNoteRelabelledBesideALinkOfItsKeyKeepsTheParsedMeasures() {
        var document = MarkdownParser.parse(SourceBuffer("See [^x] here.\n\n[ ^x]: /u\n\n[^x]: note\n"))
        let relabelled = document.replaceText(in: 2..<3, ofLeaf: 2, with: "y")
        #expect(relabelled)
        #expect(document.references.footnotes == ["^y"])
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(document.leaves[0].summary == MarkdownParser.parse(SourceBuffer(bytes: saved.bytes)).leaves[0].summary)
    }

    /// A note relabelled leaves an edited link of its key (`[t][^x]`, pasted with a definition of its own) as it was,
    /// though a link's label in the file reads as that key too (`[ ^x]`).
    @Test
    func aNoteRelabelledLeavesALinkOfItsKeyLinkingWhereItDid() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[ ^x]: /u\n\n[^x]: note\n"))
        _ = document.paste(DocumentFragment(markdown: "[t][^x]", definitions: "[ ^x]: /other"), at: DocumentPosition(index: 0, offset: 6))
        let pasted = MarkdownSerializer.serialize(document)
        #expect(String(utf8: pasted.bytes).hasPrefix("Intro.[t](/other)"))
        let relabelled = document.replaceText(in: 2..<3, ofLeaf: 2, with: "y")
        #expect(relabelled)
        #expect(document.references.footnotes == ["^y"])
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes).hasPrefix("Intro.[t](/other)"))
    }

    /// A note's label changed changes no link's definition: one keeps the title parsing read for it on the line after,
    /// though reading its leaf alone wouldn't, as with any edit that changes no link.
    @Test
    func aNoteRelabelledKeepsTheLinksDefinitionsAsParsed() {
        var document = MarkdownParser.parse(SourceBuffer("[c]: /c\n\"Quoted\" text here.\n\nSee [c].\n\n[^1]: note\n"))
        let parsed = document.references.definitions
        let relabelled = document.replaceText(in: 2..<3, ofLeaf: 3, with: "2")
        #expect(relabelled)
        #expect(document.references.footnotes == ["^2"])
        #expect(document.references.definitions == parsed)
    }

    /// A note relabelled changes no label a block links through, though a link's label reads as the note's key
    /// (`[ ^x]`); its key is still one whose marker may read otherwise, where another reference follows (`[^x][^y]`).
    @Test
    func aNoteRelabelledChangesNoLabelLinkedThrough() {
        let before = MarkdownParser.parse(SourceBuffer("See [^x].\n\n[ ^x]: /u\n\n[^x]: note\n"))
        var after = before
        let relabelled = after.replaceText(in: 2..<3, ofLeaf: 2, with: "y")
        #expect(relabelled)
        #expect(after.references.labels(changedFrom: before.references).isEmpty)
        #expect(after.references.footnotes(changedFrom: before.references) == ["^x", "^y"])
    }

    /// A note in a quote left unfinished, then saved, is read again once a link it names comes to be defined: its first
    /// line, read past the quote's prefix, opens no footnote, so the file reads a paragraph linking there. One finished
    /// is left be.
    @Test(arguments: [("[^1: see [bar]", true), ("[^1]: see [bar]", false)])
    func aQuotedNoteLeftUnfinishedIsReadAgainOnceALinkItNamesIsDefined(_ note: String, readAgain: Bool) {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n> [^1]: A note.\n\nA.\n\n[baz]: /z\n"))
        document.replaceContent(at: 1, with: .text(note))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        document = saved.document
        #expect(document.leaves[1].kind == .raw(.footnoteDefinition) && !document.leaves[1].isDirty)
        document.replaceContent(at: 3, with: .text("[bar]: /z"))
        #expect(document.leaves[1].isDirty == readAgain)
    }

    /// Footnotes in a quote, in a list item, and in a file whose lines end in CR LF or a lone CR follow label edits as
    /// at the top level.
    @Test(arguments: [
        "See [^a].\n\n> [^a]: First.\n> [^b]: Second.\n",
        // Four columns in, which only the item's own prefix taken off leaves as notes.
        "10. See [^a].\n\n    [^a]: First.\n    [^b]: Second.\n",
        "See [^a].\r\n\r\n[^a]: First.\r\n[^b]: Second.\r\n",
        "See [^a].\r\r[^a]: First.\r[^b]: Second.\r"
    ])
    func labelEditsFollowInContainersAndLineEndings(_ source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves[1].kind == .raw(.footnoteDefinition))
        #expect(document.references.footnotes == ["^a", "^b"])
        let typed = document.replaceText(in: 2..<3, ofLeaf: 1, with: "c")
        #expect(typed)
        #expect(document.references.footnotes == ["^b", "^c"])
        expectSavedWithoutReparsing(document)
    }

    /// Blocks holding definitions inserted or deleted add or take away their labels; a link's definition turned into a
    /// footnote's takes its label from the links into the footnotes.
    @Test
    func definitionLeavesInsertedAndDeletedChangeTheLabels() {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes))
        document.delete(1..<2)
        #expect(document.references.footnotes.isEmpty)
        document.insert([(kind: .raw(.footnoteDefinition), content: .text("[^new]: Inserted."))], at: 1, containers: .root)
        #expect(document.references.footnotes == ["^new"])
        expectSavedWithoutReparsing(document)

        var linked = MarkdownParser.parse(SourceBuffer("See [1].\n\n[1]: note\n"))
        let typed = linked.replaceText(in: 1..<1, ofLeaf: 1, with: "^")
        #expect(typed)
        #expect(linked.leaves[1].kind == .raw(.footnoteDefinition))
        #expect(linked.references.definitions.isEmpty)
        #expect(linked.references.footnotes == ["^1"])
        expectSavedWithoutReparsing(linked)
    }

    /// A footnote written among link definitions, which cmark (footnotes off) reads as one more of them, defines its label
    /// as edits to that block change it.
    @Test
    func aFootnoteAmongLinkDefinitionsFollowsEdits() throws {
        var document = MarkdownParser.parse(SourceBuffer("See [x] and [^1].\n\n[x]: /u\n[^1]: y\n"))
        #expect(document.leaves[1].kind == .raw(.referenceDefinition))
        #expect(document.references.footnotes == ["^1"])
        let text = document.content(at: 1).asText
        let range = try #require(text.range(of: "^1"))
        let start = text.utf16.distance(from: text.startIndex, to: range.lowerBound)
        let replaced = document.replaceText(in: start..<(start + 2), ofLeaf: 1, with: "^2")
        #expect(replaced)
        #expect(document.references.footnotes == ["^2"])
        #expect(document.references.definition(for: "x") != nil)
        expectSavedWithoutReparsing(document)
    }

    /// A note made a paragraph defines nothing; one moved out of a quote still defines its labels when another note's
    /// edit reads them all again.
    @Test
    func aNoteMadeAParagraphOrMovedFollows() {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes))
        document.changeKind(at: 1, to: .paragraph)
        #expect(document.references.footnotes.isEmpty)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: MarkdownSerializer.serialize(document).bytes)).references.footnotes.isEmpty)

        // Another note's label typed after the move reads the moved one again, through the prefixes it was written with.
        var quoted = MarkdownParser.parse(SourceBuffer("See [^a].\n\n> [^a]: First.\n> [^b]: Second.\n\n[^z]: Other.\n"))
        quoted.move(1..<2, to: 3, replacingFrames: 1, with: .root)
        #expect(quoted.leaves[2].containers.depth == 0)
        let typed = quoted.replaceText(in: 2..<3, ofLeaf: 1, with: "y")
        #expect(typed)
        #expect(quoted.references.footnotes == ["^a", "^b", "^y"])
        expectSavedWithoutReparsing(quoted)
    }

    /// A footnote among link definitions defines its label only where the file reads it among them, or as a block of its
    /// own after them: a half-typed title leaves the block a paragraph.
    @Test(arguments: [
        ("[h]: https://example.com\n[^1]: https://example.com/src\n", "https://example.com", "https://example.com \"Ti", [String]()),
        ("[h]: /u\n[^1]: /v\n", "[^1]: /v", "[^1]: /v\nmore text", ["^1"]),
        ("[h]: /u\n[^1]: /v\n", "/u", "/u\nmore text", []),
        // Past its definitions, a footnote reads as a block of its own, whose label is defined.
        ("[h]: /u\n[^1]: /v\n", "/v", "Some note text.", ["^1"])
    ])
    func aFootnoteAmongLinkDefinitionsCountsWhereTheFileReadsIt(source: String, old: String, new: String, labels: [String]) throws {
        var document = MarkdownParser.parse(SourceBuffer("See [h] and [^1].\n\n" + source))
        let text = document.content(at: 1).asText
        let range = try #require(text.range(of: old))
        let start = text.utf16.distance(from: text.startIndex, to: range.lowerBound)
        let replaced = document.replaceText(in: start..<(start + old.utf16.count), ofLeaf: 1, with: new)
        #expect(replaced)
        #expect(document.references.footnotes == Set(labels))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).references.footnotes == document.references.footnotes)
    }

    /// Blocks pasted into a definition, whose rest joins the last of them, leave each block the sort of definition its
    /// text is, so the labels are the file's.
    @Test(arguments: [
        ("See [x] and [^a] and [^b].\n\n[x]: https://example.com\n", 1, 0, "[^a]: One.\n\n[^b]: Two.\n", ["^a", "^b"]),
        ("[x]: /u\n[^1]: y\n", 0, 0, "x\n\n[^p]: a\n", ["^1", "^p"]),
        ("[^a]: First.\n[^b]: Second.\n", 0, 6, "x\n\n[y]: /u\n", ["^a", "^b"])
    ])
    func blocksPastedIntoADefinitionKeepTheLabelsTheFileReads(source: String, leaf: Int, offset: Int, pasted: String, labels: [String]) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        _ = document.paste(DocumentFragment(markdown: pasted), at: DocumentPosition(index: leaf, offset: offset))
        #expect(document.references.footnotes == Set(labels))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).references == document.references)
    }

    /// A note whose text reads as an address, right above a link's definition, is one block, which cmark (footnotes off)
    /// reads as two link definitions: the note's continues to the next line, as with footnotes on, so it defines no link,
    /// whether the file is untouched or the note's text is typed in.
    @Test(arguments: ["\n", "\r\n"])
    func aNoteAboveALinksDefinitionDefinesNoLink(_ lineEnding: String) {
        let source = ["See [^1] and [repo].", "", "[^1]: https://example.com/paper", "[repo]: https://github.com/x/y", ""]
            .joined(separator: lineEnding)
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves[1].kind == .raw(.footnoteDefinition))
        #expect(document.references.footnotes == ["^1"])
        #expect(document.references.definitions.isEmpty)
        expectSavedWithoutReparsing(document)
        let typed = document.replaceText(in: 6..<6, ofLeaf: 1, with: "x")
        #expect(typed)
        expectSavedWithoutReparsing(document)
    }

    /// A note escaped as a paragraph's text (`\[^n]: note`), pasted after another block, stays a paragraph defining
    /// nothing: only a definition's leftover text is read as its sort anew.
    @Test
    func anEscapedNotePastedStaysAParagraph() {
        var document = MarkdownParser.parse(SourceBuffer("Text here.\n"))
        _ = document.paste(DocumentFragment(markdown: "a\n\n\\[^n]: note\n\nb\n"), at: DocumentPosition(index: 0, offset: 4))
        #expect(document.leaves.allSatisfy { $0.kind == .paragraph })
        #expect(document.references.footnotes.isEmpty)
        expectSavedWithoutReparsing(document)
    }

    /// A model whose footnote labels aren't the file's follows the file once saved, as for links' definitions.
    @Test
    func aSaveReadingOtherLabelsFollowsTheFile() {
        var document = MarkdownParser.parse(SourceBuffer(Self.notes))
        let typed = document.replaceText(in: 6..<11, ofLeaf: 1, with: "Revised")
        #expect(typed)
        document.references = ReferenceTable()
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.isReparsed)
        #expect(serialized.document.references.footnotes == ["^a", "^b"])
    }

    /// The saved file, read again, defines the labels the model does, so the save keeps the model.
    func expectSavedWithoutReparsing(_ document: MarkdownDocument, sourceLocation: SourceLocation = #_sourceLocation) {
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed, sourceLocation: sourceLocation)
        #expect(serialized.document.references.footnotes == document.references.footnotes, sourceLocation: sourceLocation)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).references == document.references, sourceLocation: sourceLocation)
    }
}
