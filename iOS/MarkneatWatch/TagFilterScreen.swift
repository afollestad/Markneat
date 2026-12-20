import MarkneatAppCore
import SwiftUI

/// The workspace's tags, each of which narrows the root to the notes carrying it.
struct TagFilterScreen: View {
    let browser: WorkspaceBrowser

    var body: some View {
        List {
            let tags = browser.filterTags()
            ForEach(tags) { tag in
                Toggle(isOn: Binding(get: { browser.isFiltering(by: tag.name) }, set: { browser.setFiltering($0, by: tag.name) })) {
                    TagFilterLabel(name: tag.name, count: tag.count)
                }
            }
            if tags.isEmpty, !browser.hasReadTags {
                ProgressView("Finding tags…")
            } else if tags.isEmpty {
                Text("No notes carry tags yet.")
                    .foregroundStyle(.secondary)
            } else if !browser.tagFilters.isEmpty {
                Button("Clear", role: .destructive) { browser.clearTagFilters() }
            }
        }
        .navigationTitle("Tags")
    }
}

/// A tag's pill and how many notes carry it, apart from its `Toggle`, for snapshots.
struct TagFilterLabel: View {
    let name: String
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TagPill(text: name)
            Text("\(count) \(count == 1 ? "note" : "notes")")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, NoteRowContent.verticalInset)
        .accessibilityElement(children: .combine)
    }
}
