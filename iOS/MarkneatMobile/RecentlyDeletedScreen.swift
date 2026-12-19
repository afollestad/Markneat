import MarkneatAppCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// Deleted items, waiting to be restored or deleted for good.
struct RecentlyDeletedScreen: View {
    @State private var model: RecentlyDeletedModel
    @State private var deleting: RecentlyDeletedTrash.Item?
    @Environment(\.dismiss) private var dismiss

    init(services: AppServices) {
        _model = State(initialValue: RecentlyDeletedModel(services: services, trash: services.profile.recentlyDeleted))
    }

    /// A screen over a model already made, as tests render one.
    init(model: RecentlyDeletedModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            List(model.items) { item in
                row(item)
                    .swipeActions(edge: .leading) {
                        Button("Restore", systemImage: "arrow.uturn.backward") { Task { await model.restore(item) } }
                            .tint(.accentColor)
                    }
                    // Not `.destructive`, which takes the row away before the question is answered.
                    .swipeActions(edge: .trailing) {
                        Button("Delete Now", systemImage: "trash") { deleting = item }
                            .tint(.red)
                    }
                    .contextMenu {
                        Button("Restore", systemImage: "arrow.uturn.backward") { Task { await model.restore(item) } }
                        Button("Delete Now", systemImage: "trash", role: .destructive) { deleting = item }
                    }
            }
            .overlay {
                if model.items.isEmpty {
                    EmptyState(
                        systemImage: "trash",
                        title: "No Recently Deleted Items",
                        message: "What you delete waits here for 30 days.",
                        size: .pane
                    )
                }
            }
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete “\(deleting?.name ?? "")” Now?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { item in
                Button("Delete Now", role: .destructive) { model.deleteNow(item) }
            } message: { _ in
                Text("This can't be undone.")
            }
            .alert(
                model.error?.title ?? "",
                isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } }),
                presenting: model.error
            ) { _ in
                Button("OK") {}
            } message: { error in
                Text(error.message)
            }
        }
        .onAppear { model.load() }
    }

    private func row(_ item: RecentlyDeletedTrash.Item) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(model.origin(of: item)), \(item.deletedAt, format: .relative(presentation: .named))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } icon: {
            Image(systemName: model.folders.contains(item.id) ? "folder" : "doc.text")
        }
    }
}
