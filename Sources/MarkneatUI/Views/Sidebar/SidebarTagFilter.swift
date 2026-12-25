import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// Picks the tags the sidebar lists only notes carrying all of, in a popover that stays open between picks, as a menu
/// wouldn't.
package struct SidebarTagFilterButton: View {
    @Bindable var model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
        let isFiltering = !model.tagFilters.isEmpty
        Button {
            model.showsTagPicker.toggle()
        } label: {
            Image(systemName: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 16))
                .foregroundStyle(isFiltering ? Color(platform: accent) : Color.secondary)
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tooltipOnly("Filter by Tags")
        .accessibilityLabel("Filter by Tags")
        .accessibilityValue(isFiltering ? model.tagFilters.joined(separator: ", ") : "Off")
        .popover(isPresented: $model.showsTagPicker, arrowEdge: .bottom) {
            SidebarTagPicker(model: model)
        }
    }
}

/// Every tag in the workspace, each with how many notes carry it, to check or uncheck.
package struct SidebarTagPicker: View {
    /// Past this many tags, a field narrows them down.
    static let searchableCount = 12

    let model: WorkspaceWindowModel
    @State private var query = ""

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
        let tags = model.filterTags()
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Filter by Tags")
                    .font(.headline)
                Spacer()
                Button("Clear") { model.clearTagFilters() }
                    .controlSize(.small)
                    .disabled(model.tagFilters.isEmpty)
            }
            if tags.isEmpty {
                emptyState
            } else {
                let isSearchable = tags.count > Self.searchableCount
                if isSearchable {
                    TextField("Find a Tag", text: $query)
                        .textFieldStyle(.roundedBorder)
                }
                // Not by a query left from a field gone as a pick took the tags to too few for it.
                let shown = query.isEmpty || !isSearchable ? tags : tags.filter { $0.name.localizedStandardContains(query) }
                if shown.isEmpty {
                    Text("No Matching Tags")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(shown) { tag in
                                SidebarTagPickerRow(tag: tag, model: model)
                            }
                        }
                        // Inside what the list clips: iOS draws a switch wider than the room it takes.
                        .padding(.horizontal, PlatformMetrics.popoverInset)
                    }
                    .padding(.horizontal, -PlatformMetrics.popoverInset)
                    .frame(maxHeight: 320)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(PlatformMetrics.popoverInset)
        .frame(width: 216 + 2 * PlatformMetrics.popoverInset)
    }

    @ViewBuilder private var emptyState: some View {
        if model.tagIndex?.isComplete == true {
            VStack(alignment: .leading, spacing: 4) {
                Text("No Tags Yet")
                    .font(.callout.weight(.semibold))
                Text("Tag a note with Insert ▸ Tags, by typing /tags in it, or from its menu in the sidebar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Finding tags…")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SidebarTagPickerRow: View {
    let tag: TagCount
    let model: WorkspaceWindowModel

    var body: some View {
        Toggle(isOn: Binding(get: { model.isFiltering(by: tag.name) }, set: { model.setFiltering($0, by: tag.name) })) {
            HStack {
                Text(tag.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(tag.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(tag.count == 1 ? "1 note" : "\(tag.count) notes")
            }
        }
        .checkboxToggleStyle()
    }
}

/// The tags filtered by, each removed by its ✕.
package struct SidebarFilterChips: View {
    let model: WorkspaceWindowModel

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
        FlowLayout(spacing: 4) {
            Text("Filtered by")
                .foregroundStyle(.secondary)
                // The group carries this label.
                .accessibilityHidden(true)
            ForEach(model.tagFilters, id: \.self) { tag in
                Button {
                    model.setFiltering(false, by: tag)
                } label: {
                    HStack(spacing: 3) {
                        Text(tag)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                }
                .buttonStyle(ChipStyle(isSelected: true, isCompact: true))
                .tooltipOnly("Remove Filter")
                .accessibilityLabel("Remove filter \(tag)")
            }
        }
        .font(.caption)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filtered by")
    }
}
