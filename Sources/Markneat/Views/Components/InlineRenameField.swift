import AppKit
import SwiftUI

/// The field behind an in-place rename in the sidebar. AppKit rather than a SwiftUI `TextField`, so it takes first
/// responder itself as it appears and reports Return, Escape, and focus moving elsewhere straight from its delegate.
struct InlineRenameField: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let accessibilityLabel: String
    /// Return, or focus moving elsewhere.
    let onCommit: () -> Void
    let onCancel: () -> Void

    /// The name an edit commits: trimmed, and `nil` when that leaves it empty or unchanged, so either keeps the old one.
    static func committedName(_ draft: String, replacing original: String) -> String? {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == original ? nil : name
    }

    func makeNSView(context: Context) -> SelfFocusingTextField {
        let field = SelfFocusingTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = font
        field.stringValue = text
        field.setAccessibilityLabel(accessibilityLabel)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: SelfFocusingTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SelfFocusingTextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 120, height: ceil(font.ascender - font.descender + font.leading) + 2)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineRenameField
        /// Set by Return and Escape, which report the end themselves, so the end of editing that handing focus back or
        /// removing the field causes doesn't report it again.
        private var hasEnded = false

        init(parent: InlineRenameField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                hasEnded = true
                parent.onCancel()
                returnFocusToList(from: control)
                return true
            case #selector(NSResponder.insertNewline(_:)):
                hasEnded = true
                parent.onCommit()
                returnFocusToList(from: control)
                return true
            default:
                return false
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            if !hasEnded {
                parent.onCommit()
            }
        }

        /// Hands the keyboard back to the sidebar's list, as Finder does, so the arrow keys keep moving through it.
        private func returnFocusToList(from control: NSControl) {
            if let table = control.enclosingTableView {
                control.window?.makeFirstResponder(table)
            }
        }
    }
}

extension NSView {
    /// The table view this view is hosted in, if any: a SwiftUI `List` row's content sits inside the `List`'s table.
    var enclosingTableView: NSTableView? {
        sequence(first: superview) { $0?.superview }
            .lazy
            .compactMap { $0 as? NSTableView }
            .first
    }
}

/// The background and accent border an in-place rename field draws.
struct InlineRenameChrome: ViewModifier {
    @Environment(\.appAccent) private var accent

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: AppMetrics.badgeCornerRadius).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: AppMetrics.badgeCornerRadius).strokeBorder(Color(nsColor: accent), lineWidth: 1))
    }
}

/// Takes first responder, with its text selected, once it's in a window, and ends editing on a click anywhere else in
/// it, as Finder's rename does. Without that, a click on something that never takes focus (a list's empty space, the
/// toolbar) would leave the field editing.
final class SelfFocusingTextField: NSTextField {
    private var clickMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            return
        }
        // A turn later, so SwiftUI's own focus handling for the update that added the field can't take it back.
        Task { @MainActor [weak self] in
            guard let self, let window else {
                return
            }
            window.makeFirstResponder(self)
            selectNameWithoutExtension()
            watchForClicksElsewhere()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            stopWatchingForClicks()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func textDidEndEditing(_ notification: Notification) {
        stopWatchingForClicks()
        super.textDidEndEditing(notification)
    }

    /// Selects the name up to its extension, as Finder does, so typing replaces `Untitled` and keeps `.md`.
    private func selectNameWithoutExtension() {
        guard let editor = currentEditor() else {
            return
        }
        let name = stringValue as NSString
        let stem = name.deletingPathExtension as NSString
        let length = stem.length > 0 && stem.length < name.length ? stem.length : name.length
        editor.selectedRange = NSRange(location: 0, length: length)
    }

    /// The click still reaches its target after editing ends, so clicking a sidebar row both commits and selects it.
    private func watchForClicksElsewhere() {
        guard clickMonitor == nil else {
            return
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            // Local event monitors run on the main thread.
            MainActor.assumeIsolated {
                guard let self, let window = self.window, event.window === window,
                      !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else {
                    return
                }
                window.makeFirstResponder(nil)
            }
            return event
        }
    }

    private func stopWatchingForClicks() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }
}
