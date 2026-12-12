import AppKit
import MarkneatEditor
import MarkneatUI
import SwiftUI

/// Opens a note row's popover once the pointer rests on it, then follows the pointer from row to row at once, as
/// tooltips do. A press, scroll, or key closes it until the pointer leaves that row.
@MainActor
final class SidebarRowPreviewController {
    static let restDelay = Duration.milliseconds(600)
    /// Between one row's exit and the next's enter, which SwiftUI may deliver either way round.
    static let leaveGrace = Duration.milliseconds(100)

    var accent: NSColor = .controlAccentColor
    /// The row the popover shows for, if it's open.
    private(set) var shownPath: String?
    private let clock: any Clock<Duration>
    private let presenter: any SidebarRowPreviewPresenter
    private let isAllowed: @MainActor () -> Bool
    private var pointer: (path: String, content: SidebarRowPreviewContent)?
    /// Rows switch without the rest delay from the first popover until the pointer leaves the rows or one is dismissed.
    private var isWarm = false
    private var suppressedPath: String?
    /// The rest delay or the leave grace, whichever runs.
    private(set) var timer: Task<Void, Never>?

    init(clock: any Clock<Duration>, presenter: any SidebarRowPreviewPresenter, isAllowed: @escaping @MainActor () -> Bool) {
        self.clock = clock
        self.presenter = presenter
        self.isAllowed = isAllowed
    }

    func hover(_ path: String, content: SidebarRowPreviewContent, inside: Bool) {
        if inside {
            entered(path, content: content)
        } else {
            if suppressedPath == path {
                suppressedPath = nil
            }
            guard pointer?.path == path else {
                return
            }
            pointer = nil
            schedule(after: Self.leaveGrace) { [weak self] in
                if self?.pointer == nil {
                    self?.reset()
                }
            }
        }
    }

    /// Closes the popover, which the row under the pointer doesn't open again until the pointer leaves it.
    func dismiss() {
        guard let pointer else {
            // Left during the grace: reset now rather than when it ends.
            reset()
            return
        }
        timer?.cancel()
        suppressedPath = pointer.path
        isWarm = false
        close()
    }

    func teardown() {
        pointer = nil
        suppressedPath = nil
        reset()
    }

    private func entered(_ path: String, content: SidebarRowPreviewContent) {
        timer?.cancel()
        pointer = (path, content)
        presenter.watchInterruptions { [weak self] in self?.dismiss() }
        guard path != suppressedPath else {
            return
        }
        if isWarm {
            present()
        } else {
            schedule(after: Self.restDelay) { [weak self] in self?.present() }
        }
    }

    /// Shows the row under the pointer, or, warm, closes the popover over one with nothing to add.
    private func present() {
        guard let pointer, pointer.path != suppressedPath, isAllowed() else {
            return
        }
        guard pointer.content.hasDetails else {
            close()
            return
        }
        isWarm = true
        shownPath = pointer.path
        presenter.show(pointer.content, of: pointer.path, accent: accent)
    }

    private func reset() {
        timer?.cancel()
        isWarm = false
        close()
        presenter.watchInterruptions(nil)
    }

    private func close() {
        guard shownPath != nil else {
            return
        }
        shownPath = nil
        presenter.close()
    }

    private func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) {
        timer?.cancel()
        timer = Task { [clock] in
            guard (try? await clock.sleep(for: delay)) != nil, !Task.isCancelled else {
                return
            }
            action()
        }
    }
}

@MainActor
protocol SidebarRowPreviewPresenter: AnyObject {
    /// Shows `content` beside `path`'s row, moving the popover there if it's open.
    func show(_ content: SidebarRowPreviewContent, of path: String, accent: NSColor)
    func close()
    /// Calls `handler` on any press, scroll, or key, and when Markneat stops being active; `nil` stops.
    func watchInterruptions(_ handler: (@MainActor () -> Void)?)
}

/// An `NSPopover` on the sidebar's trailing edge, pointing at a row.
@MainActor
final class SidebarRowPopover: SidebarRowPreviewPresenter {
    private let drag: SidebarDragController
    private var popover: NSPopover?
    private var hosting: NSHostingController<SidebarRowPreview>?
    private var handler: (@MainActor () -> Void)?
    private var monitor: Any?
    private var resignObserver: (any NSObjectProtocol)?

    init(drag: SidebarDragController) {
        self.drag = drag
    }

    isolated deinit {
        watchInterruptions(nil)
        popover?.close()
    }

    func show(_ content: SidebarRowPreviewContent, of path: String, accent: NSColor) {
        // The row's own frame rather than the one under the pointer, which rows moving under a still pointer would make
        // another note's; only its part clear of the search field and footer.
        guard drag.listHost.isOnScreen, let contentView = drag.listHost.view?.window?.contentView,
            let frame = drag.frame(of: path), let visible = drag.visibleFrame
        else {
            return
        }
        // Across the list rather than the row's content, which stops short of its trailing edge by the row's inset.
        var rect = CGRect(x: visible.minX, y: frame.minY, width: visible.width, height: frame.height).intersection(visible)
        guard !rect.isEmpty else {
            return
        }
        if !contentView.isFlipped {
            rect.origin.y = contentView.bounds.height - rect.maxY
        }
        let view = SidebarRowPreview(content: content, accent: accent)
        if let popover, let hosting, popover.isShown {
            hosting.rootView = view
            popover.positioningRect = rect
            return
        }
        let hosting = hosting ?? NSHostingController(rootView: view)
        hosting.rootView = view
        hosting.sizingOptions = .preferredContentSize
        let popover = popover ?? NSPopover()
        popover.behavior = .applicationDefined
        popover.contentViewController = hosting
        popover.appearance = contentView.effectiveAppearance
        self.hosting = hosting
        self.popover = popover
        popover.show(relativeTo: rect, of: contentView, preferredEdge: .maxX)
    }

    func close() {
        popover?.close()
    }

    func watchInterruptions(_ handler: (@MainActor () -> Void)?) {
        self.handler = handler
        guard handler != nil else {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            resignObserver.map(NotificationCenter.default.removeObserver)
            resignObserver = nil
            return
        }
        if monitor == nil {
            monitor = LocalEventMonitors.add(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]) { [weak self] _ in
                self?.handler?()
                return false
            }
        }
        if resignObserver == nil {
            let center = NotificationCenter.default
            resignObserver = center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handler?() }
            }
        }
    }
}

extension EnvironmentValues {
    /// `nil` outside the sidebar's list, where rows have no popover.
    @Entry var sidebarRowPreview: SidebarRowPreviewController?
}
