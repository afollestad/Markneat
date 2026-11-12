import AppKit
@testable import MarkneatEditor
import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat

/// Where the keyboard goes as the open file switches between source mode and the rendered view. Here because these
/// host windows, which only this suite does in this target.
extension SnapshotTests {
    /// Leaving source mode with ⌘/ hands the keyboard to the rendered view, so typing and the scroll keys still work.
    @Test
    @MainActor
    func renderedViewTakesTheKeyboardFromSourceMode() async throws {
        let pane = try await Self.hostDocumentPane()
        let (window, host) = (pane.window, pane.host)
        defer { pane.close() }
        let content = try #require(host.contentView)
        let source = try #require(Self.find(NSTextView.self, in: content))
        #expect(host.makeFirstResponder(source))

        await window.toggleSource()
        let list = try #require(await Self.settled(host) { Self.find(BlockListView.self, in: $0) })
        // The caret goes to the block source mode's caret was in, which takes the keyboard.
        try await waitUntil { (host.firstResponder as? NSView).map { $0 === list.canvas || $0.isDescendant(of: list.canvas) } == true }
        await window.deactivate()
    }

    /// The sidebar, or anything else that has the keyboard, keeps it when the rendered view appears.
    @Test
    @MainActor
    func renderedViewLeavesTheKeyboardWhereItIs() async throws {
        let pane = try await Self.hostDocumentPane()
        let (window, host) = (pane.window, pane.host)
        defer { pane.close() }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        host.contentView?.addSubview(field)
        #expect(host.makeFirstResponder(field))
        let editor = host.firstResponder

        await window.toggleSource()
        _ = await Self.settled(host) { Self.find(BlockListView.self, in: $0) }
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(host.firstResponder === editor)
        await window.deactivate()
    }

    /// `DocumentPane` in a window, showing Welcome.md in source mode with its text loaded.
    private static func hostDocumentPane() async throws -> HostedPane {
        let app = TestApp()
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let host = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 600, height: 500),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        host.isReleasedWhenClosed = false
        host.contentView = NSHostingView(rootView: DocumentPane(model: window))
        _ = await settled(host) { find(NSTextView.self, in: $0) }
        return HostedPane(app: app, window: window, host: host)
    }

    /// Lays the window out until `find` turns something up in it, or gives up after a few tries.
    private static func settled<Found>(_ host: NSWindow, _ find: (NSView) -> Found?) async -> Found? {
        for _ in 0..<20 {
            host.layoutIfNeeded()
            host.contentView?.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            if let content = host.contentView, let found = find(content) {
                return found
            }
            await Task.yield()
        }
        return nil
    }

    private static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        (view as? View) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }
}

/// A workspace window's document pane, hosted in a window of its own.
@MainActor
private struct HostedPane {
    let app: TestApp
    let window: WorkspaceWindowModel
    let host: NSWindow

    func close() {
        host.close()
        app.cleanUp()
    }
}
