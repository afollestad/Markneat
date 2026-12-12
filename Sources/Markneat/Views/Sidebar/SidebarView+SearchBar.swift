import AppKit
import MarkneatUI
import SwiftUI

/// The sidebar's search field and tag filter, in a row of their own above the files, then the tags filtered by:
/// SwiftUI's `.searchable` field leaves no room beside it.
struct SidebarSearchBar: View {
    @Bindable var model: WorkspaceWindowModel
    let focus: SidebarSearchFocus

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                SidebarSearchField(text: $model.searchQuery, focus: focus)
                    .frame(height: 28)
                SidebarTagFilterButton(model: model)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            if !model.tagFilters.isEmpty {
                SidebarFilterChips(model: model)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 9)
            }
        }
    }
}

/// Gives the search field the keyboard once it shows: Find in Workspace… asks while the sidebar may still be hidden,
/// and `NavigationSplitView` hides a collapsed column rather than removing it.
@MainActor
final class SidebarSearchFocus {
    weak var field: SidebarSearchFieldView? {
        didSet { takeIfAsked() }
    }

    private var isAsked = false

    func ask() {
        isAsked = true
        takeIfAsked()
    }

    fileprivate func takeIfAsked() {
        guard isAsked, let field, let window = field.window, !field.isHiddenOrHasHiddenAncestor else {
            return
        }
        isAsked = false
        window.makeFirstResponder(field)
    }
}

private struct SidebarSearchField: NSViewRepresentable {
    @Binding var text: String
    let focus: SidebarSearchFocus

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> SidebarSearchFieldView {
        let field = SidebarSearchFieldView()
        field.placeholderString = "Search Workspace"
        // Named by its placeholder only while empty.
        field.setAccessibilityLabel("Search Workspace")
        field.controlSize = .large
        // Typing reaches the model through the delegate; the action carries the clear button's.
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        field.delegate = context.coordinator
        field.stringValue = text
        field.focus = focus
        focus.field = field
        return field
    }

    func updateNSView(_ field: SidebarSearchFieldView, context: Context) {
        context.coordinator.text = $text
        // Set from elsewhere, as when the window shows another workspace; never over text still being composed.
        let isComposing = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if field.stringValue != text, !isComposing {
            field.stringValue = text
        }
        field.focus = focus
        if focus.field !== field {
            focus.field = field
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        @objc func searchChanged(_ field: NSSearchField) {
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField {
                searchChanged(field)
            }
        }

        /// Esc clears the field and keeps it the keyboard, and does nothing more once it's empty.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            selector == #selector(NSResponder.cancelOperation(_:)) && control.stringValue.isEmpty
        }
    }
}

final class SidebarSearchFieldView: NSSearchField {
    fileprivate weak var focus: SidebarSearchFocus?

    /// Never the key view AppKit picks as the window first shows: the list has the keyboard at launch.
    override var canBecomeKeyView: Bool {
        window?.isVisible == true && super.canBecomeKeyView
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focus?.takeIfAsked()
    }

    /// Called as a hidden ancestor, the sidebar's column, shows too.
    override func viewDidUnhide() {
        super.viewDidUnhide()
        focus?.takeIfAsked()
    }
}
