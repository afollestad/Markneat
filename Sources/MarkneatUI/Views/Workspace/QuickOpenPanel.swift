import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// Quick Open (File ▸ Quick Open…, ⇧⌘O): a field over the window that finds the workspace's files by fuzzy name, the
/// files opened lately first while it's empty. ↑ and ↓ choose, Return opens, Escape or a click outside closes.
package struct QuickOpenPanel: View {
    @Bindable var model: WorkspaceWindowModel
    @State private var selection = 0
    @FocusState private var isFieldFocused: Bool
    @Environment(\.appAccent) private var accent

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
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
                    .onSubmit { model.submitQuickOpen(selection: selection) }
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
                Text(model.quickOpenRankedTheFiles ? "No Matching Files" : "Finding files…")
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
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(platform: .separatorColor))
        }
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
        .onAppear {
            // The window lets go of the keyboard first (`quickOpenAppeared()`), then the field takes it once it's in the
            // window.
            model.quickOpenAppeared()
            Task { isFieldFocused = true }
        }
        .onDisappear { model.quickOpenDisappeared() }
        .onChange(of: model.quickOpenQuery) { selection = 0 }
        // A choice made among an earlier query's results doesn't carry over to this one's.
        .onChange(of: model.quickOpenRankedQuery) { selection = 0 }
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
}

/// Quick Open over the window while it shows, `top` below the window's top edge.
package struct QuickOpenOverlay: ViewModifier {
    let model: WorkspaceWindowModel
    let top: CGFloat

    package init(model: WorkspaceWindowModel, top: CGFloat) {
        self.model = model
        self.top = top
    }

    package func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if model.showsQuickOpen {
                ZStack(alignment: .top) {
                    // A click anywhere else closes it.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { model.closeQuickOpen() }
                    QuickOpenPanel(model: model)
                        .padding(.top, top)
                        .padding(.horizontal, 12)
                }
            }
        }
    }
}

/// The matching files, the chosen one kept in view.
private struct QuickOpenList: View {
    let results: [QuickOpenResult]
    let selection: Int
    let accent: PlatformColor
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
    let accent: PlatformColor

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .foregroundStyle(isSelected ? Color.white : .secondary)
                .accessibilityHidden(true)
            Text(Self.highlighted(result.name, at: result.nameMatches, color: isSelected ? .white : Color(platform: accent)))
                .foregroundStyle(isSelected ? Color.white : .primary)
                .lineLimit(1)
            if !result.folder.isEmpty {
                Text(Self.highlighted(result.folder, at: result.folderMatches, color: isSelected ? .white : Color(platform: accent)))
                    .font(.callout)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isSelected ? Color(platform: accent) : .clear, in: RoundedRectangle(cornerRadius: 6))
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
