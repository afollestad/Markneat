import AppKit
@testable import MarkneatEditor
import MarkneatKit
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Here because these host windows, which only this suite does in this target.
extension SnapshotTests {
    /// The open note taking its name moves its row past the one being renamed, whose field keeps the keyboard and what's
    /// typed so far.
    @Test(arguments: [("Plan.md", "Aardvark"), ("Welcome.md", "Zebra")])
    @MainActor
    func aRenamesFieldStaysAsTheOpenNoteIsNamed(renamed: String, title: String) async throws {
        let hosted = try await HostedWorkspace(files: ["Untitled.md": "# \(title)\n", renamed: "Text.\n"], open: "Untitled.md")
        defer { hosted.close() }
        let window = hosted.window
        #expect(hosted.host.makeFirstResponder(try await hosted.list().canvas))
        window.beginRename(renamed)
        let field = { (hosted.host.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0 : nil } }
        #expect(await hosted.settle { field() != nil })
        let editor = try #require(field())
        editor.insertText("Half", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let place = editor.convert(editor.bounds, to: nil).minY

        hosted.app.services.workspaceState.setAutoNamed(true, "Untitled.md", in: window.workspace)
        await window.autoName()
        #expect(window.openFile == "\(title).md")
        #expect(await hosted.settle { field().map { $0.convert($0.bounds, to: nil).minY != place } ?? true })
        #expect(field()?.string == "Half")
        #expect(window.renaming == renamed)
        #expect(window.node(at: renamed) != nil, "Not saved yet")
        await window.deactivate()
    }
}
