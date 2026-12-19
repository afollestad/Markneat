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
                    Text("#\(tag.name)")
                    Text("\(tag.count) \(tag.count == 1 ? "note" : "notes")")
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
