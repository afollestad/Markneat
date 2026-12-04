import AppKit

/// A link, image or footnote marker in the canvas's text as VoiceOver reads it
/// (`BlockListView.accessibilityAttributedText(in:)`): an element of its own, which the list keeps until its text changes
/// (`BlockListView.AccessibilityReads`). VoiceOver asks about it after the attributed string comes back, and one made for
/// that string alone is gone by then: none is announced.
/// Accessibility asks on the main thread; anywhere else this answers as an element with no place and no action.
nonisolated final class InlineAccessibilityElement: NSAccessibilityElement {
    struct Key: Hashable {
        let range: NSRange
        let role: NSAccessibility.Role
    }

    private weak var list: BlockListView?
    /// Where it is in the text (`DocumentText`'s offsets), as of the text it was made for.
    let range: NSRange
    /// A link's destination, which pressing it opens as ⌘-click does.
    let destination: String?

    init(role: NSAccessibility.Role, label: String, range: NSRange, destination: String?, list: BlockListView, parent: NSView) {
        self.list = list
        self.range = range
        self.destination = destination
        super.init()
        setAccessibilityRole(role)
        setAccessibilityLabel(label)
        setAccessibilityParent(parent)
        if let destination {
            setAccessibilityURL(URL(string: destination))
        }
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityFrame() -> NSRect {
        guard Thread.isMainThread else {
            return .zero
        }
        let list = list
        let range = range
        return MainActor.assumeIsolated {
            list?.accessibilityScreenFrame(for: range) ?? .zero
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard Thread.isMainThread, let destination else {
            return false
        }
        let list = list
        return MainActor.assumeIsolated {
            guard let open = list?.controller?.onOpenLink else {
                return false
            }
            open(destination)
            return true
        }
    }
}
