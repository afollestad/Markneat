import AppKit
@testable import MarkneatEditor
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

extension SnapshotTests {
    @Test
    @MainActor
    func aNoteLockedWhileOpenTurnsWritingToolsOffInBothModes() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "Some text.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let coordinator = try #require(list.canvas.writingToolsCoordinator)
        #expect(coordinator.preferredBehavior == .complete)

        let key = try await NoteKey.derive(from: "password", parameters: .random())
        hosted.app.services.noteKeys.add(key)
        let note = hosted.notes.appendingPathComponent("Note.md")
        try MarkdownFileStore.lock(note, with: key)
        let document = try #require(hosted.window.document)
        await document.session?.checkDisk()
        #expect(await hosted.settle { coordinator.preferredBehavior == .none })

        await hosted.window.toggleSource()
        #expect(await hosted.settle { document.editor.textView?.writingToolsBehavior == NSWritingToolsBehavior.none })
        await hosted.window.deactivate()
    }
}
