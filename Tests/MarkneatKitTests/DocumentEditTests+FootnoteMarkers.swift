import Foundation
import Testing

@testable import MarkneatKit

/// Footnote markers follow the notes as edits define them or leave them undefined, as typing and pasting make them, so
/// the model reads as the file will, and a save doesn't read the file again.
extension DocumentEditTests {
    func markerLabels(_ content: LeafContent) -> [String] {
        content.asInline.spans.compactMap { span in
            if case .footnoteReference(let label) = span.style {
                return label
            }
            return nil
        }
    }

    /// Each leaf's summary is what parsing the saved file measures, and each leaf reads as the file does.
    func expectReadsAsSaved(_ document: MarkdownDocument, sourceLocation: SourceLocation = #_sourceLocation) {
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed, sourceLocation: sourceLocation)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(reread.leaves.count == document.leaves.count, sourceLocation: sourceLocation)
        for index in 0..<min(reread.leaves.count, document.leaves.count) {
            #expect(document.leaves[index].summary == reread.leaves[index].summary, "leaf \(index)", sourceLocation: sourceLocation)
            #expect(
                PlainTextProjection.text(of: document.content(at: index)) == PlainTextProjection.text(of: reread.content(at: index)),
                "leaf \(index)",
                sourceLocation: sourceLocation
            )
        }
    }

    /// A note relabelled: an untouched paragraph's marker for the old label shows as text and its text for the new one
    /// as a marker, measured so; an edited paragraph's marker and text are converted.
    @Test
    func aNoteRelabelledTurnsMarkersAndTextAround() throws {
        var document = MarkdownParser.parse(SourceBuffer("See [^1] and [^2].\n\nEdited.\n\n[^1]: A note.\n"))
        #expect(PlainTextProjection.text(of: document.content(at: 0)) == "See \u{FFFC} and [^2].")
        document.replaceContent(at: 1, with: .inline(InlineContent(
            text: "Typed \u{FFFC} and [^2].",
            spans: [InlineSpan(6..<7, .footnoteReference(label: "1"))]
        )))
        let relabelled = document.replaceText(in: 2..<3, ofLeaf: 2, with: "2")
        #expect(relabelled)
        #expect(document.references.footnotes == ["^2"])
        #expect(PlainTextProjection.text(of: document.content(at: 0)) == "See [^1] and \u{FFFC}.")
        #expect(document.leaves[0].summary.displayLength == "See [^1] and \u{FFFC}.".utf16.count)
        #expect(document.content(at: 1).asInline.text == "Typed [^1] and \u{FFFC}.")
        #expect(markerLabels(document.content(at: 1)) == ["2"])
        expectReadsAsSaved(document)
    }

    /// A selection from one paragraph into a later one, deleted with the note between them, leaves the marker either
    /// end held as text: both ends were read while the note was still defined. The caret stays where the two met.
    @Test(arguments: [
        ("Claim[^1] and more.\n\n[^1]: Source.\n\nNext paragraph.\n", 6, 4, "Claim[^1] paragraph.", 9),
        ("Claim and more.\n\n[^1]: Source.\n\nNext[^1] paragraph.\n", 5, 0, "ClaimNext[^1] paragraph.", 5)
    ])
    func aNoteDeletedBetweenJoinedParagraphsTurnsTheirMarkersToText(_ markdown: String, start: Int, end: Int, joined: String, caret: Int) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let joint = document.delete(from: DocumentPosition(index: 0, offset: start), to: DocumentPosition(index: 2, offset: end))
        #expect(joint == DocumentPosition(index: 0, offset: caret))
        #expect(document.references.footnotes.isEmpty)
        #expect(document.leaves.count == 1)
        #expect(document.content(at: 0).asInline.text == joined)
        #expect(markerLabels(document.content(at: 0)).isEmpty)
        expectReadsAsSaved(document)
    }

    /// A selection deleted with a note or a link's definition in it, where what's left of its first block joins nothing
    /// (it ends in a note shown whole or at a divider, or starts in a table's row, never cut): the caret goes to that
    /// block's end as it reads now, past the text its marker or link went back to.
    @Test(arguments: [
        ("Claim[^1] and more.\n\n[^1]: Source.\n", [0, 10, 1, 13], Set([1]), "Claim[^1] and"),
        ("Claim[^1] and more.\n\n[^1]: Source.\n\n---\n", [0, 10, 2, 0], Set<Int>(), "Claim[^1] and"),
        ("See [docs]\n\n[docs]: /u\n\n---\n", [0, 8, 2, 0], Set<Int>(), "See [docs]"),
        ("| A | B |\n| --- | --- |\n| x | see[^1] |\n\n[^1]: Source.\n", [2, 1, 3, 13], Set([3]), "x\tsee[^1]")
    ])
    func aDefinitionDeletedPastABlockCarriesTheCaretToItsEnd(_ markdown: String, ends: [Int], whole: Set<Int>, left: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let start = DocumentPosition(index: ends[0], offset: ends[1])
        let caret = document.delete(from: start, to: DocumentPosition(index: ends[2], offset: ends[3]), whole: whole)
        #expect(document.references.footnotes.isEmpty)
        #expect(PlainTextProjection.text(of: document.content(at: start.index)) == left)
        #expect(caret == DocumentPosition(index: start.index, offset: left.utf16.count))
        expectReadsAsSaved(document)
    }

    /// Text typed before its note is defined turns into markers once it is, and back once the note is deleted.
    @Test
    func aNoteAddedAndDeletedTurnsTypedTextAround() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\nOther.\n"))
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "Typed [^n] and [^n].", spans: [InlineSpan(15..<19, .emphasis(.asterisk))])))
        expectReadsAsSaved(document)
        document.insert([(kind: .raw(.footnoteDefinition), content: .text("[^n]: A note."))], at: 2, containers: .root)
        #expect(document.references.footnotes == ["^n"])
        #expect(markerLabels(document.content(at: 0)) == ["n", "n"])
        #expect(document.content(at: 0).asInline.text == "Typed \u{FFFC} and \u{FFFC}.")
        #expect(document.content(at: 0).asInline.spans.contains(InlineSpan(12..<13, .emphasis(.asterisk))))
        expectReadsAsSaved(document)
        document.delete(2..<3)
        #expect(document.references.footnotes.isEmpty)
        #expect(document.content(at: 0).asInline.text == "Typed [^n] and [^n].")
        expectReadsAsSaved(document)
    }

    /// A link's definition taking a note's key, `[ ^1]: /u`, which cmark reads `[^1]` as first, turns an edited
    /// paragraph's marker back to text, and its deletion turns the text into a marker again.
    @Test
    func aLinksDefinitionTakingANotesKeyTurnsMarkersAround() {
        var document = MarkdownParser.parse(SourceBuffer("Edited [^1] x.\n\n[^1]: One.\n"))
        document.replaceContent(at: 0, with: .inline(document.content(at: 0).asInline.replacing(0..<1, with: "e")))
        #expect(markerLabels(document.content(at: 0)) == ["1"])
        document.insert([(kind: .raw(.referenceDefinition), content: .text("[ ^1]: /u"))], at: 2, containers: .root)
        #expect(document.references.definition(for: "^1") != nil)
        #expect(document.content(at: 0).asInline.text == "edited [^1] x.")
        expectReadsAsSaved(document)
        document.delete(2..<3)
        #expect(markerLabels(document.content(at: 0)) == ["1"])
        expectReadsAsSaved(document)
    }

    /// Every marker an edited paragraph holds turns back to text at once as its note goes, a style over one stretching
    /// over its text, the runs kept as written past them moving with them; and back again as the note returns.
    @Test(arguments: ["", " https://x.com"])
    func everyMarkerOfAParagraphTurnsAround(_ autolink: String) {
        var document = MarkdownParser.parse(SourceBuffer("*a [^n]* b [^n] c [^n] *d*\(autolink).\n\n[^n]: N.\n"))
        let content = document.content(at: 0).asInline
        document.replaceContent(at: 0, with: .inline(content.replacing(0..<1, with: "e")))
        #expect(markerLabels(document.content(at: 0)) == ["n", "n", "n"])
        document.delete(1..<2)
        let text = document.content(at: 0).asInline
        #expect(text.text == "e [^n] b [^n] c [^n] d\(autolink).")
        #expect(text.spans.first { $0.style == .emphasis(.asterisk) }?.range == 0..<6)
        expectReadsAsSaved(document)
        document.insert([(kind: .raw(.footnoteDefinition), content: .text("[^n]: N."))], at: 1, containers: .root)
        #expect(markerLabels(document.content(at: 0)) == ["n", "n", "n"])
        expectReadsAsSaved(document)
    }

    /// A note defined under a key a link takes is measured anew in an untouched block where another reference follows its
    /// own, as cmark then reads it as the note's; so is a row's whose label holds an escaped pipe.
    @Test(arguments: [
        ("][^SS][^Ä]\n\n[^ä]: Note.\n\n[ ^ss]: /u\n", "[^SS]: Note.", 0),
        ("| h |\n| - |\n| [^a\\|b] |\n\nText.\n", "[^a|b]: N.", 2)
    ])
    func aNoteDefinedLaterMeasuresTheBlocksReadingIt(_ markdown: String, definition: String, leaf: Int) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.insert([(kind: .raw(.footnoteDefinition), content: .text(definition))], at: document.leaves.count, containers: .root)
        let shown = PlainTextProjection.text(of: LeafContentReader.content(of: document.leaves[leaf], in: document))
        #expect(shown.contains("\u{FFFC}"))
        #expect(document.leaves[leaf].summary.displayLength == shown.utf16.count)
        expectReadsAsSaved(document)
    }

    /// A destination typed in a link's definition taking a note's key (`[ ^k]: /u`) changes no marker: no block is read
    /// for it.
    @Test
    func aDestinationTypedUnderANotesKeyFlipsNoMarker() {
        let before = MarkdownParser.parse(SourceBuffer("See [^k] here.\n\n[ ^k]: /u\n\n[^k]: Note.\n"))
        var after = before
        let typed = after.replaceText(in: 7..<7, ofLeaf: 1, with: "x")
        #expect(typed)
        #expect(after.references.footnotes(changedFrom: before.references).isEmpty)
    }

    /// A marker in HTML's `<code>`, whose text is Markdown's, saves as `[^label]` when the code is edited, and goes back
    /// to text and then to a marker again as its note is relabelled away and back.
    @Test
    func aMarkerInHTMLCodeSavesAndFollowsItsNote() {
        var document = MarkdownParser.parse(SourceBuffer("See <code>a [^1] b</code> x.\n\n[^1]: One.\n"))
        document.replaceContent(at: 0, with: .inline(document.content(at: 0).asInline.replacing(5..<6, with: "z")))
        #expect(markerLabels(document.content(at: 0)) == ["1"])
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes).hasPrefix("See <code>az[^1] b</code> x.\n"))
        for (label, markers) in [("2", [String]()), ("1", ["1"])] {
            let relabelled = document.replaceText(in: 2..<3, ofLeaf: 1, with: label)
            #expect(relabelled)
            #expect(markerLabels(document.content(at: 0)) == markers)
            expectReadsAsSaved(document)
        }
    }

    /// An edited HTML `<code>` holding a marker saves as `<code>` with the marker in it: one at its start, with a `^` or
    /// an address written right before it, or outside code after a `^`.
    @Test(arguments: [
        ("x <code>[^1]a</code> y.", 3..<4, "b", true),
        ("x <code>a[^1]b</code> y.", 2..<3, "^", true),
        ("x <code>a[^1]b</code> y.", 2..<3, "http://x.co", true),
        ("x a[^1]b y.", 2..<3, "^", false)
    ])
    func anEditedCodeKeepsItsMarker(_ paragraph: String, _ range: Range<Int>, _ typed: String, coded: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(paragraph + "\n\n[^1]: One.\n"))
        document.replaceContent(at: 0, with: .inline(document.content(at: 0).asInline.replacing(range, with: typed)))
        #expect(markerLabels(document.content(at: 0)) == ["1"])
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes).contains("<code>") == coded)
    }

    /// An image in an edited HTML `<code>` is written as an image, at the code's start or past its text.
    @Test(arguments: ["x <code>![i](/u) y</code> a.", "x <code>y ![i](/u)</code> a."])
    func anEditedCodeKeepsItsImage(_ paragraph: String) {
        var document = MarkdownParser.parse(SourceBuffer(paragraph + "\n\n[^1]: One.\n"))
        let content = document.content(at: 0).asInline
        let place = content.text.utf16.count - 4
        document.replaceContent(at: 0, with: .inline(content.replacing(place..<place, with: "q")))
        expectReadsAsSaved(document)
        let written = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(written.contains("![i](/u)") && written.contains("<code>") && !written.contains("\u{FFFC}"))
    }

    /// A marker in a paragraph whose line endings don't match its breaks (one inside a code span) shows as a marker, and
    /// an edit writes it as `[^label]`, not escaped text.
    @Test
    func aMarkerBesideAnUnmatchedLineEndingShowsAndSaves() {
        var document = MarkdownParser.parse(SourceBuffer("Line\nsee `a\nb` and [^1].\n\n[^1]: One.\n"))
        #expect(markerLabels(document.content(at: 0)) == ["1"])
        document.replaceContent(at: 0, with: .inline(document.content(at: 0).asInline.replacing(0..<0, with: "X")))
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes).contains("and [^1]."))
    }

    /// A reference running over a line ending past nested or escaped brackets, a bracket an autolink, HTML or a link's
    /// destination hides, a code span's `]`, a backslash break, or a long label, reads
    /// with footnotes off, its text kept, and an edit keeps it; an escaped `[` before a line ending leaves the block's
    /// marker.
    @Test(arguments: [
        "[^1] [^a [b]\nc] x\ny", "See[^1] and [^x [y]\nz] more\ntext.", "[^1] [^a \\]\nb] x\ny", "[^1] [^a `]`\nb] x\ny",
        "[^1] [^" + String(repeating: "a", count: 1_200) + "\nb] x\ny", "[^1]\n[^a <http://x]>\n[]] and\nc",
        "[^1]\n[^a <http://x[>\n[]] and\nc", "[^1]\n[^a <b title=\"]\">\n[]] and\nc", "[^1]\n[^a <!-- ] -->\n[]] and\nc",
        "[^1]\n[^a [b](</x]>) []\n[]] and\nc", "[^a\\\nb] and [^1]"
    ])
    func aReferenceOverALineEndKeepsItsText(_ paragraph: String) {
        var document = MarkdownParser.parse(SourceBuffer(paragraph + "\n\n[^1]: One.\n"))
        let shown = PlainTextProjection.text(of: document.content(at: 0))
        #expect(shown.components(separatedBy: "[^").count == 3, "\(shown.debugDescription)")
        document.replaceContent(at: 0, with: .inline(document.content(at: 0).asInline.replacing(0..<0, with: "X")))
        expectReadsAsSaved(document)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: MarkdownSerializer.serialize(document).bytes))
        #expect(PlainTextProjection.text(of: reread.content(at: 0)) == "X" + shown)
        let escaped = MarkdownParser.parse(SourceBuffer("\\[^x\ny] and [^1]\n\n[^1]: One.\n"))
        #expect(markerLabels(escaped.content(at: 0)) == ["1"])
    }

    /// An unclosed `[^` in a code span or HTML, as a page about Markdown or regular expressions writes, leaves the block's
    /// markers as markers, and an edit saves them so.
    @Test(arguments: ["A regex `[^a-z` and a note[^1].", "Write <kbd>[^</kbd> to cite[^1].", "Open one with `[^`,\nclose it with `]`, as here[^1]."])
    func anOpenerInCodeLeavesTheBlocksMarkers(_ paragraph: String) {
        var document = MarkdownParser.parse(SourceBuffer(paragraph + "\n\n[^1]: One.\n"))
        #expect(markerLabels(document.content(at: 0)) == ["1"])
        let content = document.content(at: 0).asInline
        document.replaceContent(at: 0, with: .inline(content.replacing(content.length..<content.length, with: " X")))
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes).contains("[^1]. X\n"))
    }

    /// An image that is the whole of an HTML `<code>` run keeps its code when the block is written afresh; `^` before a
    /// link's `[`, which swift-cmark would open an attribute at, is escaped where no note is defined too.
    @Test
    func anImageAloneInCodeKeepsItsCode() {
        var document = MarkdownParser.parse(SourceBuffer("x <code>![a](/b)</code> y\n\n[^1]: One.\n"))
        let content = document.content(at: 0).asInline
        document.replaceContent(at: 0, with: .inline(InlineContent(
            text: content.text, spans: content.spans + [InlineSpan(0..<content.length, .strong(.asterisk))]
        )))
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes).hasPrefix("**x <code>![a](/b)</code> y**\n"))
        var plain = MarkdownParser.parse(SourceBuffer("Text.\n"))
        plain.replaceContent(at: 0, with: .inline(InlineContent(text: "x^a", spans: [InlineSpan(2..<3, .link(LinkSpec(destination: "/u")))])))
        expectReadsAsSaved(plain)
        #expect(String(utf8: MarkdownSerializer.serialize(plain).bytes) == "x\\^[a](/u)\n")
    }

    /// Thousands of blocks citing a note, measured again on every core once the labels are read, each measure their
    /// content's.
    @Test
    func manyBlocksCitingANoteMeasureTheirContent() {
        let blocks = (0..<3_000).map { "Block \($0) cites [^n] and *more*." }.joined(separator: "\n\n")
        let document = MarkdownParser.parse(SourceBuffer(blocks + "\n\n[^n]: The note.\n"))
        for index in stride(from: 0, to: 3_000, by: 7) {
            let shown = PlainTextProjection.text(of: document.content(at: index))
            #expect(document.leaves[index].summary.displayLength == shown.utf16.count, "leaf \(index)")
            #expect(shown.contains("\u{FFFC}"), "leaf \(index)")
        }
    }

    /// `[^label]` typed in HTML's `<code>` becomes a marker in code, saved inside it; the run's pieces are written as
    /// three `<code>` runs, as touching code never joins.
    @Test
    func aMarkerTypedInCodeSavesInsideIt() throws {
        var document = MarkdownParser.parse(SourceBuffer("x <code>a b</code> y.\n\n[^1]: One.\n"))
        let typed = document.content(at: 0).asInline.replacing(3..<3, with: "[^1]")
        let match = try #require(InputRules.match(typed, caret: 7, references: document.references))
        document.replaceContent(at: 0, with: .inline(match.content))
        #expect(markerLabels(document.content(at: 0)) == ["1"])
        expectReadsAsSaved(document)
        let written = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(written.hasPrefix("x <code>a</code><code>[^1]</code><code> b</code> y.\n"))
    }

    /// A fragment settled into a destination whose link takes a note's key measures again the blocks naming it `[ ^x]`,
    /// which read as that link now.
    @Test
    func aSettledFragmentMeasuresItsBlocksNamingTheKeyPastBlanks() {
        let destination = MarkdownParser.parse(SourceBuffer("Here.\n\n[^x]: Note.\n\n[ ^x]: /u\n"))
        let fragment = DocumentFragment(markdown: "See [ ^x] and [^x][y].\n\nMore [ ^x].")
            .settlingFootnotes(into: destination.references)
        for index in fragment.document.leaves.indices {
            let shown = PlainTextProjection.text(of: fragment.document.content(at: index))
            #expect(fragment.document.leaves[index].summary.displayLength == shown.utf16.count, "leaf \(index)")
        }
    }

    /// A run kept as written whose source holds the label's text escaped as well as not doesn't say which text is which:
    /// it's written afresh, every such text staying text, as the file then reads.
    @Test
    func aRunHoldingTheLabelEscapedAndNotStaysText() {
        var document = MarkdownParser.parse(SourceBuffer("a [^n] and \\[^n] b *c*.\n\n[^m]: Note.\n"))
        // Typed in the emphasis, past the run kept as written.
        document.replaceContent(at: 0, with: .inline(document.content(at: 0).asInline.replacing(18..<19, with: "d")))
        #expect(document.content(at: 0).asInline.origins.contains { $0.source.contains("\\[^n]") })
        let relabelled = document.replaceText(in: 2..<3, ofLeaf: 1, with: "n")
        #expect(relabelled)
        #expect(document.content(at: 0).asInline.text == "a [^n] and [^n] b d.")
        expectReadsAsSaved(document)
    }

    /// A reference in an image's alt text running over a line ending, which cmark misplaces, reads with footnotes off,
    /// and an edit writes it back.
    @Test
    func anAltsReferenceOverALineEndKeepsItsText() throws {
        var document = MarkdownParser.parse(SourceBuffer("x\n![a [^1\n] b](/u) z\n\n[^1]: One.\n"))
        let image = try #require(document.content(at: 0).asInline.spans.first { if case .image = $0.style { true } else { false } })
        if case .image(let spec) = image.style {
            #expect(spec.alt == "a [^1 ] b")
        }
        let content = document.content(at: 0).asInline
        document.replaceContent(at: 0, with: .inline(content.replacing(content.length..<content.length, with: "!")))
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes).contains("[^1\n] b"))
    }

    /// A place in a block whose markers went back to text is carried to the same text: past each marker its text took the
    /// place of, and from inside a text that became a marker to after it.
    @Test
    func aPlaceIsCarriedPastEachMarkerThatFlipped() {
        let old = MarkdownParser.parse(SourceBuffer("[^a] x [^b] y\n\n[^a]: A.\n\n[^b]: B.\n"))
        var new = old
        new.delete(1..<3)
        #expect(new.content(at: 0).asInline.text == "[^a] x [^b] y")
        let carried = places([0, 1, 3, 5, 6], from: old, to: new)
        #expect(carried == [0, 4, 6, 11, 12])
        let back = places([0, 2, 4, 8, 11], from: new, to: old)
        #expect(back == [0, 1, 1, 5, 5])
    }

    /// A relabel turning one marker to text and another text to a marker leaves the block as long as it was, and a place
    /// past the first is carried past its text all the same.
    @Test
    func aPlaceIsCarriedWhereTheBlockKeepsItsLength() {
        let old = MarkdownParser.parse(SourceBuffer("See [^1] and [^2].\n\n[^1]: A note.\n"))
        var new = old
        let replaced = new.replaceText(in: 2..<3, ofLeaf: 1, with: "2")
        #expect(replaced)
        #expect(new.content(at: 0).asInline.text == "See [^1] and \u{FFFC}.")
        #expect(places([5], from: old, to: new) == [8])
    }

    /// Where two links' brackets come back as their definition goes, a place before them stays before the first's, one
    /// between them is carried past it, and one at the end of the second's text stays inside its brackets.
    @Test
    func aPlaceIsCarriedPastEachLinkThatWentBackToText() {
        let old = MarkdownParser.parse(SourceBuffer("See [x][foo] caret here [y][foo] end.\n\n[foo]: /u\n"))
        var new = old
        let relabelled = new.replaceText(in: 1..<4, ofLeaf: 1, with: "bar")
        #expect(relabelled)
        #expect(new.content(at: 0).asInline.text == "See [x][foo] caret here [y][foo] end.")
        let carried = places([4, 6, 18, 23], from: old, to: new)
        #expect(carried == [4, 13, 26, 37])
    }

    /// Offsets in leaf 0 of `old` carried to `new` (`MarkdownDocument.position(of:relinkedFrom:)`).
    private func places(_ offsets: [Int], from old: MarkdownDocument, to new: MarkdownDocument) -> [Int] {
        let text = Array(PlainTextProjection.text(of: old.content(at: 0)).utf16)
        return offsets.map { new.position(of: DocumentPosition(index: 0, offset: $0), relinkedFrom: text).offset }
    }

    /// Text the file wrote escaped, in a run kept as written, stays text, as the file reads it, when its note comes to be
    /// defined; text in code too.
    @Test
    func escapedOrCodedTextStaysText() {
        var document = MarkdownParser.parse(SourceBuffer("A \\[^n] b `[^n]` c [^n].\n\n[^m]: A note.\n"))
        let length = document.content(at: 0).length
        document.replaceContent(at: 0, with: .inline(document.content(at: 0).asInline.replacing((length - 1)..<length, with: "!")))
        let relabelled = document.replaceText(in: 2..<3, ofLeaf: 1, with: "n")
        #expect(relabelled)
        #expect(document.content(at: 0).asInline.text == "A [^n] b [^n] c \u{FFFC}!")
        expectReadsAsSaved(document)
    }

    /// `[^label]` typed becomes its marker only for a note defined, and not in code but HTML's `<code>`, which holds
    /// Markdown.
    @Test
    func typingALabelsClosingBracketMakesTheMarker() throws {
        let references = MarkdownParser.parse(SourceBuffer("[^1]: A note.\n")).references
        let match = try #require(InputRules.match(InlineContent(text: "See [^1]"), caret: 8, references: references))
        #expect(match.content.text == "See \u{FFFC}")
        #expect(match.style == .footnoteReference(label: "1"))
        #expect(match.caret == 5)
        #expect(InputRules.match(InlineContent(text: "See [^2]"), caret: 8, references: references) == nil)
        #expect(InputRules.match(InlineContent(text: "See [^1]"), caret: 8) == nil)
        let coded = InlineContent(text: "See [^1]", spans: [InlineSpan(4..<8, .code(backticks: 1))])
        #expect(InputRules.match(coded, caret: 8, references: references) == nil)
        let htmlCoded = InlineContent(text: "See [^1]", spans: [InlineSpan(4..<8, .code(backticks: 0))])
        #expect(InputRules.match(htmlCoded, caret: 8, references: references)?.style == .footnoteReference(label: "1"))
        let emphasized = InlineContent(text: "See [^1]", spans: [InlineSpan(0..<8, .emphasis(.asterisk))])
        let inEmphasis = try #require(InputRules.match(emphasized, caret: 8, references: references))
        #expect(inEmphasis.content.spans.contains(InlineSpan(0..<5, .emphasis(.asterisk))))
        #expect(InputRules.mayClose("]"))
    }

    /// Pasted, a fragment's markers read through the notes the destination defines and those it brings: a copy's marker
    /// for a note the destination lacks pastes as text, its text for one the destination defines as a marker.
    @Test
    func pastedMarkersFollowTheDestinationsNotes() {
        var source = MarkdownParser.parse(SourceBuffer("Copied[^9] and [^1].\n\n[^9]: Elsewhere.\n"))
        source.replaceContent(at: 0, with: .inline(source.content(at: 0).asInline.replacing(0..<1, with: "K")))
        let end = DocumentPosition(index: 0, offset: source.content(at: 0).length)
        let fragment = source.fragment(from: DocumentPosition(index: 0, offset: 0), to: end)
        var document = MarkdownParser.parse(SourceBuffer("Here.\n\n[^1]: A note.\n"))
        document.paste(fragment, at: DocumentPosition(index: 0, offset: 5))
        #expect(document.content(at: 0).asInline.text == "Here.Kopied[^9] and \u{FFFC}.")
        expectReadsAsSaved(document)
        var plain = MarkdownParser.parse(SourceBuffer("Here.\n\n[^1]: A note.\n"))
        plain.paste(DocumentFragment(markdown: "Pasted [^1] and [^2]."), at: DocumentPosition(index: 0, offset: 5))
        #expect(plain.content(at: 0).asInline.text == "Here.Pasted \u{FFFC} and [^2].")
        expectReadsAsSaved(plain)
    }

    /// A note a fragment brings counts only where the paste keeps its definition: one whose text joins the target's
    /// before it, or that a cell takes in, leaves its markers text, and the paste ends after the same text. (One at the
    /// paste's end stays a note: `aNotePastedIntoAParagraphKeepsApartFromItsTail`.)
    @Test
    func aNotePastedOntoTextLeavesItsMarkersText() {
        var document = MarkdownParser.parse(SourceBuffer("ABCD\n"))
        let end = document.paste(DocumentFragment(markdown: "[^5]: Five.\n\nSee [^5]\n"), at: DocumentPosition(index: 0, offset: 2))
        #expect(document.references.footnotes.isEmpty)
        let texts = (0..<document.leaves.count).map { document.content(at: $0).asInline.text }
        #expect(!texts.joined().contains("\u{FFFC}"))
        #expect(texts[end.index].dropFirst(end.offset).hasPrefix("CD"))
        expectReadsAsSaved(document)
        let table = MarkdownParser.parse(SourceBuffer("| A | B |\n| --- | --- |\n| x | y |\n"))
        for copied in ["See [^5]\n\n[^5]: Five.\n", "[^5]: Five.\n\nSee [^5]\n"] {
            let cell = table.cellPaste(DocumentFragment(markdown: copied), inRowAt: 2, from: 0, to: 1)
            #expect(!cell.text.contains("\u{FFFC}"), "\(copied)")
        }
    }
}
