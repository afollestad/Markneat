import AppKit
import MarkneatTestSupport
import Observation
import Testing

@testable import Markneat
@testable import MarkneatKit
@testable import MarkneatUI

@MainActor
struct SidebarRowPreviewControllerTests {
    private let clock = ManualClock()
    private let presenter = RecordingPresenter()
    private let controller: SidebarRowPreviewController

    init() {
        controller = SidebarRowPreviewController(clock: clock, presenter: presenter) { [presenter] in presenter.allowsShowing }
    }

    @Test
    func showsOnceThePointerRests() async throws {
        controller.hover("a.md", content: .tagged("a"), inside: true)
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay - .milliseconds(1))
        #expect(clock.pendingSleepers == 1)

        clock.advance(by: .milliseconds(1))
        try await waitUntil { presenter.shown == ["a"] }
        #expect(controller.shownPath == "a.md")
    }

    @Test
    func switchesRowsAtOnceWhileShown() async throws {
        try await show("a")
        controller.hover("a.md", content: .tagged("a"), inside: false)
        controller.hover("b.md", content: .tagged("b"), inside: true)

        #expect(presenter.shown == ["a", "b"])
        #expect(controller.shownPath == "b.md")
    }

    @Test
    func keepsShowingWhenTheNextRowEntersFirst() async throws {
        try await show("a")
        controller.hover("b.md", content: .tagged("b"), inside: true)
        controller.hover("a.md", content: .tagged("a"), inside: false)

        #expect(clock.pendingSleepers == 0)
        #expect(controller.shownPath == "b.md")
        #expect(presenter.closes == 0)
    }

    @Test
    func leavingTheRowsClosesAndTheNextWaits() async throws {
        try await show("a")
        controller.hover("a.md", content: .tagged("a"), inside: false)
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.leaveGrace)
        try await waitUntil { presenter.closes == 1 }
        #expect(presenter.isWatching == false)

        controller.hover("b.md", content: .tagged("b"), inside: true)
        #expect(presenter.shown == ["a"])
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay)
        try await waitUntil { presenter.shown == ["a", "b"] }
    }

    @Test
    func neverShowsARowWithNothingToAdd() async throws {
        let empty = SidebarRowPreviewContent(name: "a", summary: FileSummary(path: "a.md", state: .loading), tags: FileTags(tags: []))
        controller.hover("a.md", content: empty, inside: true)
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay)
        await controller.timer?.value

        #expect(presenter.shown.isEmpty)
        #expect(controller.shownPath == nil)
    }

    @Test
    func showsASummaryThatArrivedWhileResting() async throws {
        let summary = FileSummary(path: "a.md", state: .loading)
        controller.hover("a.md", content: SidebarRowPreviewContent(name: "a", summary: summary, tags: nil), inside: true)
        summary.state = .text("Notes from the trip.")
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay)

        try await waitUntil { presenter.shown == ["a"] }
    }

    @Test
    func aDismissedRowWaitsForThePointerToLeave() async throws {
        try await show("a")
        presenter.interrupt()
        #expect(presenter.closes == 1)

        controller.hover("a.md", content: .tagged("a"), inside: true)
        #expect(clock.pendingSleepers == 0)

        controller.hover("a.md", content: .tagged("a"), inside: false)
        controller.hover("a.md", content: .tagged("a"), inside: true)
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay)
        try await waitUntil { presenter.shown == ["a", "a"] }
    }

    @Test
    func aDismissDuringTheLeaveGraceStopsWatching() async throws {
        try await show("a")
        controller.hover("a.md", content: .tagged("a"), inside: false)
        presenter.interrupt()

        #expect(presenter.isWatching == false)
    }

    @Test
    func waitsWhileNotAllowed() async throws {
        presenter.allowsShowing = false
        controller.hover("a.md", content: .tagged("a"), inside: true)
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay)
        await controller.timer?.value
        #expect(presenter.shown.isEmpty)

        presenter.allowsShowing = true
        controller.hover("b.md", content: .tagged("b"), inside: true)
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay)
        try await waitUntil { presenter.shown == ["b"] }
    }

    private func show(_ name: String) async throws {
        controller.hover("\(name).md", content: .tagged(name), inside: true)
        await clock.waitForSleepers(1)
        clock.advance(by: SidebarRowPreviewController.restDelay)
        try await waitUntil { presenter.shown == [name] }
    }
}

/// Observable, for `waitUntil`.
@MainActor
@Observable
private final class RecordingPresenter: SidebarRowPreviewPresenter {
    /// What the controller's `isAllowed` answers.
    var allowsShowing = true
    private(set) var shown: [String] = []
    private(set) var closes = 0
    @ObservationIgnored private var handler: (@MainActor () -> Void)?

    var isWatching: Bool {
        handler != nil
    }

    func show(_ content: SidebarRowPreviewContent, of path: String, accent: NSColor) {
        shown.append(content.name)
    }

    func close() {
        closes += 1
    }

    func watchInterruptions(_ handler: (@MainActor () -> Void)?) {
        self.handler = handler
    }

    func interrupt() {
        handler?()
    }
}

private extension SidebarRowPreviewContent {
    @MainActor
    static func tagged(_ name: String) -> SidebarRowPreviewContent {
        SidebarRowPreviewContent(name: name, summary: nil, tags: FileTags(tags: ["travel"]))
    }
}
