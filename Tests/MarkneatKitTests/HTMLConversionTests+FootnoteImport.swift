import Foundation
import Testing

@testable import MarkneatKit

/// Footnotes in pasted HTML (`HTMLFootnotes`): the numbers other renderers raise become markers, and their list of
/// notes definitions, numbered in the list's order.
extension HTMLConversionTests {
    private func imported(_ html: String) throws -> String {
        String(utf8: try #require(HTMLImporter.fragment(from: html)).markdown)
    }

    /// GitHub's page for `A claim[^1] and another[^note].` with a two-paragraph `[^note]`, as its Markdown API renders
    /// it: the references lead to their notes by address, which a browser's copy writes in full, and a named note
    /// takes the number it shows.
    @Test
    func importingReadsGitHubsFootnotes() throws {
        let markdown = try imported("""
            <p>A claim<sup><a href="https://github.com/o/r#user-content-fn-1-9339" id="user-content-fnref-1-9339" data-footnote-ref="" \
            aria-describedby="footnote-label">1</a></sup> and another<sup><a href="#user-content-fn-note-9339" \
            id="user-content-fnref-note-9339" data-footnote-ref="" aria-describedby="footnote-label">2</a></sup>.</p>
            <section data-footnotes="" class="footnotes"><h2 id="footnote-label" class="sr-only">Footnotes</h2>
            <ol>
            <li id="user-content-fn-1-9339">
            <p>The first note with <em>emphasis</em>. <a href="#user-content-fnref-1-9339" data-footnote-backref="" \
            aria-label="Back to reference 1" class="data-footnote-backref">↩</a></p>
            </li>
            <li id="user-content-fn-note-9339">
            <p>A named note.</p>
            <p>With a second paragraph and <code class="notranslate">code</code>. <a href="#user-content-fnref-note-9339" \
            data-footnote-backref="" aria-label="Back to reference 2" class="data-footnote-backref">↩</a></p>
            </li>
            </ol>
            </section>
            """)
        #expect(markdown == """
            A claim[^1] and another[^2].

            [^1]: The first note with *emphasis*.

            [^2]: A named note.

                With a second paragraph and `code`.

            """)
    }

    /// pandoc links its number around the `<sup>`, and a note there names another; markdown-it brackets the number, and
    /// writes a second reference to a note as `[1:1]`, which only its address tells.
    @Test
    func importingReadsPandocsAndMarkdownItsFootnotes() throws {
        let pandoc = try imported("""
            <p>A claim<a href="#fn1" class="footnote-ref" id="fnref1" role="doc-noteref"><sup>1</sup></a> and \
            another.<a href="#fn2" class="footnote-ref" id="fnref2" role="doc-noteref"><sup>2</sup></a></p>
            <section id="footnotes" class="footnotes footnotes-end-of-document" role="doc-endnotes">
            <hr />
            <ol>
            <li id="fn1"><p>The first note.<a href="#fnref1" class="footnote-back" role="doc-backlink">↩︎</a></p></li>
            <li id="fn2"><p>See <a href="https://example.com">here</a>.<a href="#fn1" class="footnote-ref" id="fnref3" \
            role="doc-noteref"><sup>1</sup></a><a href="#fnref2" class="footnote-back" role="doc-backlink">↩︎</a></p></li>
            </ol>
            </section>
            """)
        #expect(pandoc == "A claim[^1] and another.[^2]\n\n[^1]: The first note.\n\n[^2]: See [here](https://example.com).[^1]\n")
        let markdownIt = try imported("""
            <p>A claim<sup class="footnote-ref"><a href="#fn1" id="fnref1">[1]</a></sup> again\
            <sup class="footnote-ref"><a href="#fn1" id="fnref1:1">[1:1]</a></sup>.</p>
            <hr class="footnotes-sep">
            <section class="footnotes">
            <ol class="footnotes-list">
            <li id="fn1" class="footnote-item"><p>The note. <a href="#fnref1" class="footnote-backref">↩︎</a> \
            <a href="#fnref1:1" class="footnote-backref">↩︎</a></p>
            </li>
            </ol>
            </section>
            """)
        #expect(markdownIt == "A claim[^1] again[^1].\n\n[^1]: The note.\n")
    }

    /// kramdown (Jekyll) writes its addresses `fn:1`; Python-Markdown (MkDocs) holds its notes in a `footnote`, under a
    /// rule. Both part a note from its link back with a no-break space.
    @Test
    func importingReadsKramdownsAndPythonMarkdownsFootnotes() throws {
        let kramdown = try imported("""
            <p>A claim<sup id="fnref:1" role="doc-noteref"><a href="#fn:1" class="footnote" rel="footnote">1</a></sup> here.</p>
            <div class="footnotes" role="doc-endnotes">
              <ol>
                <li id="fn:1" role="doc-endnote">
                  <p>The note.&nbsp;<a href="#fnref:1" class="reversefootnote" role="doc-backlink">&#8617;</a></p>
                </li>
              </ol>
            </div>
            """)
        #expect(kramdown == "A claim[^1] here.\n\n[^1]: The note.\n")
        let pythonMarkdown = try imported("""
            <p>A claim<sup id="fnref:1"><a class="footnote-ref" href="#fn:1">1</a></sup> here.</p>
            <div class="footnote">
            <hr />
            <ol>
            <li id="fn:1">
            <p>The note.&#160;<a class="footnote-backref" href="#fnref:1" title="Jump back to footnote 1 in the text">&#8617;</a></p>
            </li>
            </ol>
            </div>
            """)
        #expect(pythonMarkdown == "A claim[^1] here.\n\n[^1]: The note.\n")
    }

    /// What Markneat writes reads back: an exported page's notes, found by address, and a copy's, which has none, by
    /// the numbers shown. The notes come back in the page's order, a list in one and a row's marker too.
    @Test
    func markneatsOwnFootnotesReadBack() throws {
        let document = MarkdownParser.parse(SourceBuffer("""
            Text[^b] and again[^b], then[^1].

            [^1]: First *note*, see [^b].

                - A list

            [^b]: Second.

            | A[^1] |
            | - |

            """))
        let expected = """
            Text[^1] and again[^1], then[^2].

            | A[^2] |
            | --- |

            [^1]: Second.

            [^2]: First *note*, see [^1].

                - A list

            """
        #expect(try imported(HTMLRenderer.html(of: document)) == expected)
        #expect(try imported(HTMLRenderer.page(of: document)) == expected)
    }

    /// A number copied without its note stays the link it was; notes copied alone are still notes, an empty one too.
    @Test
    func importingPairsEachReferenceWithItsNote() throws {
        let reference = "<sup><a href=\"#user-content-fn-1\" data-footnote-ref>1</a></sup>"
        #expect(try imported("<p>A claim\(reference) <b>x</b>.</p>") == "A claim[1](#user-content-fn-1) **x**.\n")
        // Another page's note of that number isn't its note.
        #expect(try imported("<p>A claim\(reference).</p><ol><li id=\"fn-4\">Four.</li></ol>") == "A claim[1](#user-content-fn-1).\n\n[^1]: Four.\n")
        #expect(try imported("<ol><li id=\"fn1\"><p>One.</p><li id=\"fn2\"></ol>") == "[^1]: One.\n\n[^2]:\n")
        // Two comments' notes, each list numbered from 1, are numbered on.
        let comments = "<p>A<sup><a href=\"#user-content-fn-1-aa\">1</a></sup>.</p><ol><li id=\"user-content-fn-1-aa\">One.</li></ol>"
            + "<p>B<sup><a href=\"#user-content-fn-1-bb\">1</a></sup>.</p><ol><li id=\"user-content-fn-1-bb\">Two.</li></ol>"
        #expect(try imported(comments) == "A[^1].\n\nB[^2].\n\n[^1]: One.\n\n[^2]: Two.\n")
    }

    /// LessWrong's numbers and links back carry no mark read here, and are told by where each leads; marked-footnote
    /// marks its links back and addresses them its own way.
    @Test
    func importingTellsReferencesAndLinksBackByAddressOrMark() throws {
        let lessWrong = "<p>A claim<span class=\"footnote-reference\" id=\"fnrefjmk2hj6c4ds\"><sup><a href=\"#fnjmk2hj6c4ds\">[1]</a></sup>"
            + "</span>.</p><ol class=\"footnote-section footnotes\"><li class=\"footnote-item\" id=\"fnjmk2hj6c4ds\">"
            + "<span class=\"footnote-back-link\"><sup><strong><a href=\"#fnrefjmk2hj6c4ds\">^</a></strong></sup></span>"
            + "<div class=\"footnote-content\"><p>First.</p></div></li></ol>"
        #expect(try imported(lessWrong) == "A claim[^1].\n\n[^1]: First.\n")
        let marked = "<p>A claim<sup><a id=\"footnote-ref-1\" href=\"#footnote-1\" data-footnote-ref>1</a></sup>.</p>"
            + "<section class=\"footnotes\" data-footnotes><ol><li id=\"footnote-1\">"
            + "<p>The note. <a href=\"#footnote-ref-1\" data-footnote-backref>↩</a></p></li></ol></section>"
        #expect(try imported(marked) == "A claim[^1].\n\n[^1]: The note.\n")
    }

    /// Sphinx gives each note the class Python-Markdown gives its list of them, and an item's `id` can start as a
    /// note's does.
    @Test
    func importingLeavesOtherListsLists() throws {
        #expect(try imported("<aside class=\"footnote\"><p>Steps:</p><ol><li>One.</li></ol></aside>") == "Steps:\n\n1. One.\n")
        #expect(try imported("<ol><li id=\"fnord\">One.</li></ol>") == "1. One.\n")
    }

    @Test
    func anImportedNoteTakesAFreeLabelWherePasted() throws {
        let fragment = try #require(HTMLImporter.fragment(from: """
            <p>Theirs<sup class="footnote-ref">1</sup>.</p><section class="footnotes" data-footnotes><ol><li><p>Note.</p></li></ol></section>
            """))
        var document = MarkdownParser.parse(SourceBuffer("Here[^1].\n\n[^1]: Mine.\n"))
        document.insertParagraph(after: 1)
        document.paste(fragment, at: DocumentPosition(index: 2, offset: 0))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes) == "Here[^1].\n\n[^1]: Mine.\n\nTheirs[^2].\n\n[^2]: Note.\n")
    }
}
