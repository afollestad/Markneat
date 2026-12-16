import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Replace renaming a definition's label, through the find client: the references find can't reach follow it.
extension EditorWindowTests {
    /// Replaces `ranges` through the find client, as the find bar's Replace, or Replace All, hands them over.
    func replaceFound(_ ranges: [NSRange], with string: String, _ editing: Editing) {
        let client = editing.list.findClient
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ranges.map { _ in string }))
        for range in ranges.reversed() {
            client.replaceCharacters(in: range, with: string)
        }
        client.didReplaceCharacters()
    }

    private func markerLabels(_ editing: Editing, leaf: Int) -> [String] {
        editing.document.content(at: leaf).asInline.spans.compactMap { span in
            if case .footnoteReference(let label) = span.style {
                return label
            }
            return nil
        }
    }

    /// Issue #26's steps: the untouched paragraph's marker shows the new label, the save writes it, and one undo puts
    /// back both.
    @Test
    func replaceAllRenamingANoteKeepsItsMarker() {
        let source = "Text[^note].\n\nA note[^note].\n\n[^note]: A remark.\n"
        let editing = Editing(source)
        defer { editing.close() }
        replaceFound([Self.match("note", inLeaf: 1, editing), Self.match("note", inLeaf: 2, editing)], with: "memo", editing)
        #expect(editing.text(0) == "Text\u{FFFC}.")
        #expect(markerLabels(editing, leaf: 0) == ["memo"])
        #expect(markerLabels(editing, leaf: 1) == ["memo"])
        #expect(Self.view(editing, leaf: 0)?.string == "Text\u{FFFC}.")
        #expect(editing.markdown == "Text[^memo].\n\nA memo[^memo].\n\n[^memo]: A remark.\n")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == source)
        #expect(markerLabels(editing, leaf: 0) == ["note"])
        #expect(!editing.controller.undoManager.canUndo)
    }

    @Test
    func replaceRenamingANoteRelabelsAParagraphShownInSegments() throws {
        let words = (0..<60_000).map { "w\($0)" }.joined(separator: " ")
        let source = "See[^note] " + words + "\n\n[^note]: A remark.\n"
        let editing = Editing(source)
        defer { editing.close() }
        let id = editing.document.leaves[0].id
        let count = try #require(editing.list.engine.segmented[id]).segmentCount
        replaceFound([Self.match("note", inLeaf: 1, editing)], with: "memo", editing)
        #expect(editing.markdown == source.replacingOccurrences(of: "note", with: "memo"))
        let segments = try #require(editing.list.engine.segmented[id])
        #expect(segments.segmentCount == count)
        #expect(editing.list.engine.mounted[0]?.view.string == segments.segment(0))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == source)
    }

    /// Typed beside afterwards, its block, shown afresh, keeps the new label too.
    @Test
    func replaceRenamingANoteKeepsItsMarker() {
        let editing = Editing("See[^note] here.\n\n[^note]: A remark.\n")
        defer { editing.close() }
        replaceFound([Self.match("note", inLeaf: 1, editing)], with: "memo", editing)
        #expect(editing.text(0) == "See\u{FFFC} here.")
        #expect(markerLabels(editing, leaf: 0) == ["memo"])
        editing.place(0, 0)
        editing.type("x")
        #expect(editing.markdown == "xSee[^memo] here.\n\n[^memo]: A remark.\n")
    }

    /// A reference link keeps linking, shown as it was, and is written naming the new label.
    @Test
    func replaceRenamingALinksDefinitionKeepsItsLink() {
        let editing = Editing("See [the site][ref] now.\n\n[ref]: https://example.com\n")
        defer { editing.close() }
        replaceFound([Self.match("ref", inLeaf: 1, editing)], with: "home", editing)
        #expect(Self.view(editing, leaf: 0)?.string == "See the site now.")
        let link = editing.document.content(at: 0).asInline.spans.first { if case .link = $0.style { true } else { false } }
        #expect(link?.style == .link(LinkSpec(destination: "https://example.com", title: nil, form: .reference(label: "home"))))
        #expect(editing.markdown == "See [the site][home] now.\n\n[home]: https://example.com\n")
    }
}
