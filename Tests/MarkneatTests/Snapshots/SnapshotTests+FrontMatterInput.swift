import AppKit
@testable import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// A new tag typed in the front matter header, not yet entered, as its file goes.
extension SnapshotTests {
    enum FileLeaving: CaseIterable, Sendable {
        case switching
        case closing
    }

    @Test(arguments: FileLeaving.allCases, [false, true])
    @MainActor
    func aTypedTagLandsAsItsFileGoes(_ leaving: FileLeaving, withFrontMatter: Bool) async throws {
        let text = withFrontMatter ? "---\ntitle: Trip\n---\n\nOne.\n" : "One.\n"
        let hosted = try await HostedWorkspace(files: ["Note.md": text, "Other.md": "Two.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: withFrontMatter ? 1 : 0, offset: 2))
        list.engine.insertBlock(.tags)
        let field = try #require((list.engine.frontMatterHeader?.host as? FrontMatterHeaderHost)?.field(for: .newTag))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("beach", replacementRange: editor.selectedRange())

        switch leaving {
        case .switching:
            await hosted.window.open("Other.md")
        case .closing:
            hosted.host.close()
        }
        await hosted.window.deactivate()
        try await waitUntil { session.phase == .closed }
        #expect(try String(contentsOf: session.url, encoding: .utf8).contains("tags: [beach]"))
    }
}
