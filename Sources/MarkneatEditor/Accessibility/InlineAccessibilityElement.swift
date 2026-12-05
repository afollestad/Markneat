import AppKit

/// A link, image, footnote marker or note's opening in the canvas's text as VoiceOver reads it
/// (`BlockListView.accessibilityAttributedText(in:)`): an element of its own, which the list keeps until its text changes
/// (`BlockListView.AccessibilityReads`). VoiceOver asks about it after the attributed string comes back, and one made for
/// that string alone is gone by then: none is announced.
/// Accessibility asks on the main thread; anywhere else this answers as an element with no place and no action.
nonisolated final class InlineAccessibilityElement: NSAccessibilityElement {
    struct Key: Hashable {
        let range: NSRange
        let role: NSAccessibility.Role
    }

    /// What pressing it does, as the pointer does there.
    enum Press {
        /// Opens a link's destination, as ⌘-click does.
        case open(String)
        /// Shows the note a marker labeled so names, as ⌘-click does.
        case footnote(String)
        /// Goes back to the first marker naming the note labeled so, as a click on its `↩︎` does.
        case backlink(String)
    }

    private weak var list: BlockListView?
    /// Where it is in the text (`DocumentText`'s offsets), as of the text it was made for.
    let range: NSRange
    let press: Press?

    init(role: NSAccessibility.Role, label: String, range: NSRange, press: Press?, list: BlockListView, parent: NSView) {
        self.list = list
        self.range = range
        self.press = press
        super.init()
        setAccessibilityRole(role)
        setAccessibilityLabel(label)
        setAccessibilityParent(parent)
        if case .open(let destination) = press {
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
        guard Thread.isMainThread, let press else {
            return false
        }
        let list = list
        return MainActor.assumeIsolated {
            guard let list else {
                return false
            }
            switch press {
            case .open(let destination):
                guard let open = list.controller?.onOpenLink else {
                    return false
                }
                open(destination)
                return true
            case .footnote(let label):
                return list.showFootnote(label)
            case .backlink(let label):
                return list.showFirstReference(to: label)
            }
        }
    }
}
