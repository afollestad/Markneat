import AppKit
import MarkneatEditor
import MarkneatEditorCore
import MarkneatUI
import SwiftUI

/// The field behind an in-place rename in the sidebar. AppKit rather than a SwiftUI `TextField`, so it takes first
/// responder itself as it appears and reports Return, Escape, and focus moving elsewhere straight from its delegate.
struct InlineRenameField: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let accessibilityLabel: String
    /// Holds a note's name without the extension shown after it: fits its text, and starts with all of it selected.
    var isStem = false
    /// Return, or focus moving elsewhere.
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> SelfFocusingTextField {
        let field = SelfFocusingTextField()
        field.isStem = isStem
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
        let available = proposal.width ?? 120
        // The cell's insets either side of the text, which must fit whole or it scrolls its start away.
        let width = isStem ? min(available, ceil((text as NSString).size(withAttributes: [.font: font]).width) + 4) : available
        return CGSize(width: width, height: ceil(font.ascender - font.descender + font.leading) + 2)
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
    /// `InlineRenameField.isStem`.
    var isStem = false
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
            selectName()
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

    /// Selects the name up to any extension, as Finder does, so typing replaces `Untitled` and keeps it.
    private func selectName() {
        guard let editor = currentEditor() else {
            return
        }
        let name = stringValue as NSString
        let stem = name.deletingPathExtension as NSString
        let length = !isStem && stem.length > 0 && stem.length < name.length ? stem.length : name.length
        editor.selectedRange = NSRange(location: 0, length: length)
    }

    /// The click still reaches its target after editing ends, so clicking a sidebar row both commits and selects it.
    private func watchForClicksElsewhere() {
        guard clickMonitor == nil else {
            return
        }
        clickMonitor = LocalEventMonitors.add(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else {
                return false
            }
            let point = convert(event.locationInWindow, from: nil)
            guard !bounds.contains(point) else {
                return false
            }
            if event.type == .leftMouseDown, !event.modifierFlags.contains(.control), isAfterText(point),
               let editor = currentEditor() as? NSTextView {
                let end = NSRange(location: (stringValue as NSString).length, length: 0)
                editor.selectedRange = end
                editor.scrollRangeToVisible(end)
                return true
            }
            window.makeFirstResponder(nil)
            return false
        }
    }

    /// In the box past a field that fits its text (`isStem`), where Finder puts the caret at the end.
    private func isAfterText(_ point: NSPoint) -> Bool {
        guard isStem, point.x > bounds.maxX, point.y >= bounds.minY, point.y <= bounds.maxY,
              let table = enclosingTableView else {
            return false
        }
        let row = convert(table.rect(ofRow: table.row(for: self)), from: table)
        return point.x <= row.maxX
    }

    private func stopWatchingForClicks() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }
}
