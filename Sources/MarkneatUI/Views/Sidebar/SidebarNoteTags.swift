import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// A note's tags from its menu in the sidebar (Tags…): each removed by its ✕, and one added by name, or by a pick of the
/// workspace's others.
package struct SidebarNoteTags: View {
    let path: String
    let model: WorkspaceWindowModel
    /// Smaller text and pills, for a pointer rather than a finger.
    let isCompact: Bool
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    package init(path: String, model: WorkspaceWindowModel, isCompact: Bool) {
        self.path = path
        self.model = model
        self.isCompact = isCompact
    }

    package var body: some View {
        let tags = model.tagIndex?.tags(for: path).tags ?? []
        let suggestions = model.suggestedTags(for: path, typed: typed)
        VStack(alignment: .leading, spacing: 10) {
            Text("Tags")
                .font(.headline)
            if tags.isEmpty {
                Text("No tags yet.")
                    .foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            Task { await model.removeTag(tag, from: path) }
                        } label: {
                            HStack(spacing: 4) {
                                Text(tag)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Image(systemName: "xmark")
                                    .imageScale(.small)
                                    .fontWeight(.bold)
                            }
                        }
                        .buttonStyle(ChipStyle(isSelected: true, isCompact: isCompact))
                        .tooltipOnly("Remove the tag “\(tag)”")
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Tags")
            }
            TextField("Add a Tag", text: $typed)
                .textFieldStyle(.roundedBorder)
                .focused($isTyping)
                .onSubmit { add(typed) }
            if let error = model.tagEditorError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !suggestions.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(suggestions, id: \.self) { tag in
                        Button {
                            add(tag)
                        } label: {
                            Label(tag, systemImage: "plus")
                                .labelStyle(SuggestionLabelStyle())
                        }
                        .buttonStyle(ChipStyle(isSelected: false, isCompact: isCompact))
                        .tooltipOnly("Add the tag “\(tag)”")
                        .accessibilityLabel("Add tag \(tag)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Suggested Tags")
            }
        }
        .font(isCompact ? .callout : .body)
        .padding(PlatformMetrics.popoverInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { isTyping = true }
    }

    /// Adds `tag`, leaving the field empty and with the keyboard for the next.
    private func add(_ tag: String) {
        typed = ""
        isTyping = true
        Task { await model.addTag(tag, to: path) }
    }
}

private struct SuggestionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
                .imageScale(.small)
                .fontWeight(.bold)
            configuration.title
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
