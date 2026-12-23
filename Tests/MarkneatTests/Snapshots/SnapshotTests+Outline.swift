import AppKit
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat

/// The outline inspector following the open file.
extension SnapshotTests {
    /// A file switched to whose session is already open (switching back to one still saving) shows its own headings,
    /// though its generation matches the file before's, which would leave the outline's reading as it was.
    @Test
    @MainActor
    func theOutlineReadsAFileWhoseSessionIsAlreadyOpen() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "# Alpha\n\nText.\n", "B.md": "# Beta\n\nMore.\n"], open: "A.md")
        defer { hosted.close() }
        hosted.window.toggleOutline()
        let first = try #require(hosted.window.document)
        #expect(await hosted.settle { first.headings.map(\.title) == ["Alpha"] })
        let claim = hosted.app.services.sessions.claim(hosted.notes.appendingPathComponent("B.md"), by: hosted.window.owner)
        guard case .session(let other) = claim else {
            Issue.record("B.md is open elsewhere")
            return
        }
        try await waitUntil { other.phase == .ready }
        #expect(other.contentGeneration == first.session?.contentGeneration)

        await hosted.window.open("B.md")
        let second = try #require(hosted.window.document)
        #expect(second.session === other)
        #expect(await hosted.settle { second.headings.map(\.title) == ["Beta"] })
        await hosted.window.deactivate()
    }

    /// The outline reads the file's headings only while it shows: the inspector builds its content hidden too, and a
    /// large file's headings walk every block. Until it has read them, it says nothing of there being none.
    @Test
    @MainActor
    func aHiddenOutlineReadsNoHeadings() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "# One\n\nText.\n\n## Two\n", "Plain.md": "Text.\n"], open: "Note.md")
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        #expect(!hosted.window.showsOutline)
        #expect(await hosted.settle { document.hasReadHeadings } == false)
        #expect(document.headings.isEmpty)

        hosted.window.showsOutline = true
        #expect(await hosted.settle { document.headings.map(\.title) == ["One", "Two"] })

        await hosted.window.open("Plain.md")
        let plain = try #require(hosted.window.document)
        #expect(await hosted.settle { plain.hasReadHeadings })
        #expect(plain.headings.isEmpty)
        await hosted.window.deactivate()
    }

    /// While it shows, the outline reads the headings again once the file changes, after a pause for typing: it named its
    /// reading after the session's generation, which isn't observed, so nothing showed the change.
    @Test
    @MainActor
    func aShownOutlineFollowsTheFile() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "# One\n"], open: "Note.md")
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        let session = try #require(document.session)
        hosted.window.showsOutline = true
        #expect(await hosted.settle { document.headings.map(\.title) == ["One"] })

        try coordinatedWrite("# One\n\n## Two\n", to: session.url)
        await session.checkDisk()
        #expect(await hosted.settle { session.document?.leaves.count == 2 })
        // Not before the pause it gives typing, which the clock hasn't reached.
        #expect(await hosted.settle { document.headings.count == 2 } == false)
        // Past the outline's pause, however many turns its reading takes to start.
        for _ in 0..<5 {
            hosted.app.clock.advance(by: OpenDocument.outlineDelay)
            if await hosted.settle({ document.headings.count == 2 }) {
                break
            }
        }
        #expect(document.headings.map(\.title) == ["One", "Two"])
        await hosted.window.deactivate()
    }

    /// Shown again after the file changed while it was hidden, the outline reads the headings at once, not after the
    /// pause it gives typing while it shows (the test's clock never moves).
    @Test
    @MainActor
    func aReshownOutlineReadsAtOnce() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "# One\n"], open: "Note.md")
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        let session = try #require(document.session)
        hosted.window.showsOutline = true
        #expect(await hosted.settle { document.headings.map(\.title) == ["One"] })

        hosted.window.showsOutline = false
        try coordinatedWrite("# Two\n", to: session.url)
        await session.checkDisk()
        #expect(await hosted.settle { session.document.map { PlainTextProjection.text(of: $0.content(at: 0)) } == "Two" })
        hosted.window.showsOutline = true
        #expect(await hosted.settle { document.headings.map(\.title) == ["Two"] })
        await hosted.window.deactivate()
    }

    /// A press on a heading's row (VoiceOver's), or Return on the row the arrow keys chose, takes the file to that
    /// heading, and leaves nothing selected; so does the keyboard leaving the table.
    @Test
    @MainActor
    func anOutlineRowTakesTheFileToItsHeading() throws {
        let headings = ["Intro", "Usage", "Notes"].enumerated().map {
            OutlineHeading(id: BlockID(rawValue: UInt64($0.offset)), leaf: $0.offset * 2, level: 1, title: $0.element)
        }
        var jumps: [String] = []
        let host = Self.outlineHost(OutlineTable(headings: headings) { jumps.append($0.title) })
        defer { host.close() }
        let table = try #require(host.contentView.flatMap { HostedWorkspace.find(NSTableView.self, in: $0) })
        let cell = try #require(table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? OutlineHeadingCell)
        #expect(cell.accessibilityRole() == .button)
        #expect(cell.accessibilityLabel() == "Usage, heading level 1")
        #expect(cell.toolTip == "Usage" && cell.accessibilityHelp()?.isEmpty != false)
        #expect(cell.accessibilityPerformPress())
        #expect(jumps == ["Usage"])

        table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        let returnKey = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        table.keyDown(with: returnKey)
        #expect(jumps == ["Usage", "Notes"])
        #expect(table.selectedRow == -1)

        // A row chosen and left as the keyboard goes elsewhere lets go.
        #expect(host.makeFirstResponder(table))
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        #expect(host.makeFirstResponder(nil))
        #expect(table.selectedRow == -1)
    }

    /// An off-screen window showing `view`, laid out.
    private static func outlineHost(_ view: some View) -> NSWindow {
        let host = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 240, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = NSHostingView(rootView: view.frame(width: 240, height: 400))
        host.layoutIfNeeded()
        host.contentView?.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        return host
    }
}
