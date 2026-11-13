import AppKit
import MarkneatKit
import SwiftUI

/// Quick Open (File ▸ Quick Open…, ⇧⌘O): a field over the window that finds the workspace's files by fuzzy name, the
/// files opened lately first while it's empty. ↑ and ↓ choose, Return opens, Escape or a click outside closes.
struct QuickOpenPanel: View {
    @Bindable var model: WorkspaceWindowModel
    @State private var selection = 0
    @FocusState private var isFieldFocused: Bool
    @State private var returnFocus = ReturnFocus()
    @Environment(\.appAccent) private var accent

    var body: some View {
        let results = model.quickOpenResults
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Open Quickly", text: $model.quickOpenQuery)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFieldFocused)
                    .onSubmit { open(results) }
                    .onKeyPress(.downArrow) { move(by: 1, in: results) }
                    .onKeyPress(.upArrow) { move(by: -1, in: results) }
                    .onKeyPress(.escape) {
                        model.closeQuickOpen()
                        return .handled
                    }
                    .accessibilityLabel("File name")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            Divider()
            if results.isEmpty {
                Text(model.fileIndex == nil ? "Finding files…" : "No Matching Files")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
            } else {
                QuickOpenList(results: results, selection: selection, accent: accent) { path in
                    model.openQuickly(path)
                }
            }
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: .separatorColor))
        }
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
        .onAppear {
            // The editor's text views hold the keyboard outside SwiftUI's focus, and keep it from a field focused as it
            // appears: typing meant for the field would go into the document. The window lets go of it first, then the
            // field takes it once it's in the window.
            let window = model.hostWindow
            returnFocus.responder = window?.firstResponder
            window?.makeFirstResponder(nil)
            Task { isFieldFocused = true }
        }
        .onDisappear {
            // Closed without opening a file: the keyboard goes back where it was, once the field (whose editor holds it
            // until the field leaves the window) is gone.
            let responder = model.quickOpenOpenedFile ? nil : returnFocus.responder as? NSView
            Task {
                // Not to a view put away meanwhile (a block scrolled off, a reload): typing would go nowhere.
                if let responder, let window = responder.window, !responder.isHiddenOrHasHiddenAncestor,
                   window.firstResponder == nil || window.firstResponder === window {
                    window.makeFirstResponder(responder)
                }
            }
        }
        .onChange(of: model.quickOpenQuery) { selection = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Open")
    }

    private func move(by step: Int, in results: [QuickOpenResult]) -> KeyPress.Result {
        guard !results.isEmpty else {
            return .handled
        }
        selection = min(max(selection + step, 0), results.count - 1)
        return .handled
    }

    private func open(_ results: [QuickOpenResult]) {
        guard results.indices.contains(selection) else {
            return
        }
        model.openQuickly(results[selection].path)
    }
}

/// The matching files, the chosen one kept in view.
private struct QuickOpenList: View {
    let results: [QuickOpenResult]
    let selection: Int
    let accent: NSColor
    let open: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                        QuickOpenRow(result: result, isSelected: index == selection, accent: accent)
                            .id(result.id)
                            .contentShape(Rectangle())
                            .onTapGesture { open(result.path) }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { open(result.path) }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 360)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: selection) {
                if results.indices.contains(selection) {
                    proxy.scrollTo(results[selection].id)
                }
            }
        }
    }
}

private struct QuickOpenRow: View, Equatable {
    let result: QuickOpenResult
    let isSelected: Bool
    let accent: NSColor

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .foregroundStyle(isSelected ? Color.white : .secondary)
                .accessibilityHidden(true)
            Text(Self.highlighted(result.name, at: result.nameMatches, color: isSelected ? .white : Color(nsColor: accent)))
                .foregroundStyle(isSelected ? Color.white : .primary)
                .lineLimit(1)
            if !result.folder.isEmpty {
                Text(Self.highlighted(result.folder, at: result.folderMatches, color: isSelected ? .white : Color(nsColor: accent)))
                    .font(.callout)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isSelected ? Color(nsColor: accent) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// `text` with the characters at `offsets` bold and in `color`.
    static func highlighted(_ text: String, at offsets: [Int], color: Color) -> AttributedString {
        var attributed = AttributedString()
        let matched = Set(offsets)
        for (offset, character) in text.enumerated() {
            var piece = AttributedString(String(character))
            if matched.contains(offset) {
                piece.inlinePresentationIntent = .stronglyEmphasized
                piece.foregroundColor = color
            }
            attributed += piece
        }
        return attributed
    }
}

/// What had the keyboard before Quick Open took it, held weakly: a view that goes meanwhile isn't kept.
private final class ReturnFocus {
    weak var responder: NSResponder?
}
