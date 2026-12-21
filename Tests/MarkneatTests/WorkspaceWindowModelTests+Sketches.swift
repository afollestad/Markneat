import Foundation
import MarkneatEditorCore
import MarkneatKit
import Testing

@testable import Markneat
@testable import MarkneatUI

extension WorkspaceWindowModelTests {
    @Test
    func bothEditorsDrawSketchesOnTheSystemsCanvas() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let document = try #require(window.document)
        let drawn = SketchFile(png: Data([1, 2, 3]), size: CGSize(width: 40, height: 20))
        app.system.drawsSketch = drawn

        let rendered = try #require(document.renderedEditor.drawSketch)
        #expect(await rendered(nil, 320) == drawn)
        let source = try #require(document.editor.drawSketch)
        #expect(await source(drawn, 40) == drawn)
        #expect(app.system.sketchRequests.map(\.editing) == [nil, drawn])
        #expect(app.system.sketchRequests.map(\.width) == [320, 40])
    }
}
