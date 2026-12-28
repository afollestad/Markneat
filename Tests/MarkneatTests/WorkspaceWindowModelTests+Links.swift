import Foundation
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatUI

extension WorkspaceWindowModelTests {
    @Test(arguments: ["Run.command", "Folder", "Gone.zip", "file:///tmp/a.pdf"])
    func aLinkToAnyOtherFileAsksUnlessItIsPreviewed(_ destination: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await linking(in: app)
        window.openLink(destination)
        guard case .openLink(let url) = window.confirmation else {
            Issue.record("Asked nothing")
            return
        }
        #expect(app.system.openedFiles.isEmpty)
        window.confirmation = nil
        window.confirmOpenLink(url)
        try await waitUntil { app.system.openedFiles == [url] }

        app.system.previewsFiles = true
        window.openLink(destination)
        try await waitUntil { app.system.openedFiles == [url, url] }
        #expect(window.confirmation == nil)
        #expect(app.system.opened.isEmpty)
    }

    @Test(arguments: [false, true])
    func aLinkToADocumentOpensUnasked(previews: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.previewsFiles = previews
        let window = try await linking(in: app)
        window.openLink("Plan.pdf")
        try await waitUntil { app.system.openedFiles.map(\.lastPathComponent) == ["Plan.pdf"] }
        #expect(window.confirmation == nil)
    }

    @Test
    func anotherAppsLinkAsksEvenWherePreviewsShow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.previewsFiles = true
        let window = try await linking(in: app)
        let url = try #require(URL(string: "shortcuts://run"))
        window.openLink(url.absoluteString)
        #expect(window.confirmation == .openLink(url))
        window.confirmOpenLink(url)
        #expect(app.system.opened == [url])
        #expect(app.system.openedFiles.isEmpty)
    }

    private func linking(in app: TestApp) async throws -> WorkspaceWindowModel {
        _ = try Self.notes(in: app, files: ["A.md": "A\n", "Run.command": "", "Folder/B.md": "", "Plan.pdf": "%PDF"])
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        return window
    }
}
