import AppKit
import SwiftUI

/// What SwiftUI can't set on a window: the file it represents, which gives the title its proxy icon and path menu, and
/// whether that file has unsaved changes, which dots the close button. It also hands over the `NSWindow` itself.
struct WindowConfigurator: NSViewRepresentable {
    let representedURL: URL?
    let isDocumentEdited: Bool
    let onWindow: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowConfiguratorView {
        let view = WindowConfiguratorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: WindowConfiguratorView, context: Context) {
        view.onWindow = onWindow
        view.representedURL = representedURL
        view.isDocumentEdited = isDocumentEdited
        view.apply()
    }
}

final class WindowConfiguratorView: NSView {
    var representedURL: URL?
    var isDocumentEdited = false
    var onWindow: (@MainActor (NSWindow) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            onWindow?(window)
        }
        apply()
    }

    func apply() {
        guard let window else {
            return
        }
        if window.representedURL != representedURL {
            window.representedURL = representedURL
        }
        if window.isDocumentEdited != isDocumentEdited {
            window.isDocumentEdited = isDocumentEdited
        }
    }
}
