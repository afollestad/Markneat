import AppKit
import Foundation
import MarkneatEditor
import MarkneatKit
import MarkneatTestSupport
import PDFKit
import Testing

@testable import Markneat

/// File ▸ Print… and Export as PDF… through the window's model: one at a time, showing its progress once laying out
/// takes a moment, and printing the file it was asked for.
extension WorkspaceWindowModelTests {
    /// A solid PNG for a web image to serve.
    static func servedPNG() throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    /// A window with `A.md`, showing a web image `host` serves, open with web images allowed, and `B.md` beside it.
    static func printingWindow(_ app: TestApp, host: TestImageHost) async throws -> WorkspaceWindowModel {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n\nA's text.\n\n![photo](\(host.url("photo.png").absoluteString))\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        try Data("# B\n\nB's text.\n".utf8).write(to: notes.appendingPathComponent("B.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        window.allowRemoteImages()
        return window
    }

    /// A print waiting on a slow web image shows its progress after a moment, refuses a PDF asked for meanwhile without
    /// asking where it goes, and once the image comes, prints the file ⌘P was pressed in under its own title, though
    /// another file opened in the meantime.
    @Test
    func aSlowPrintShowsProgressAndPrintsTheFileItWasAskedFor() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = TestImageHost(serving: try Self.servedPNG(), holds: true)
        defer { host.remove() }
        let window = try await Self.printingWindow(app, host: host)
        let printing = Task { await window.printDocument() }
        try await waitUntil { host.requests == 1 }
        #expect(window.isPrinting && window.exportProgress == nil)
        await window.exportPDF()
        #expect(app.system.exportDestinationQuestions == 0)
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.exportProgress != nil }

        await window.open("B.md")
        #expect(window.openFile == "B.md")
        host.release()
        await printing.value
        #expect(!window.isPrinting && window.exportProgress == nil)
        let operation = try #require(app.system.printOperations.first)
        let view = try #require(operation.view as? DocumentPrintView)
        #expect(app.system.printOperations.count == 1 && operation.jobTitle == "A" && view.title == "A")
        await window.deactivate()
    }

    /// A PDF is of the file it was asked for in, though another opens while the person picks where it goes.
    @Test
    func aPDFIsOfTheFileItWasAskedForIn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# A\n\nA's text.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        try Data("# B\n\nB's text.\n".utf8).write(to: notes.appendingPathComponent("B.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        app.system.exportDestination = folder.url.appendingPathComponent("A.pdf")
        app.system.whileChoosingExportDestination = { await window.open("B.md") }
        await window.exportPDF()
        #expect(window.openFile == "B.md")
        let text = try #require(PDFDocument(url: folder.url.appendingPathComponent("A.pdf"))?.string)
        #expect(text.contains("A's text") && !text.contains("B's text"))
        await window.deactivate()
    }

    /// Cancel stops a print at once, though a web image it waits for hasn't answered.
    @Test
    func cancellingAPrintStopsWaitingOnItsImages() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = TestImageHost(serving: try Self.servedPNG(), holds: true)
        defer { host.remove() }
        let window = try await Self.printingWindow(app, host: host)
        let printing = Task { await window.printDocument() }
        try await waitUntil { host.requests == 1 }
        window.cancelExport()
        try await waitUntil(timeout: .seconds(5)) { !window.isPrinting }
        await printing.value
        #expect(app.system.printOperations.isEmpty && window.exportProgress == nil)
        await window.deactivate()
    }
}
