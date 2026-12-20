import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// Deleted items, waiting to be restored or deleted for good.
struct RecentlyDeletedScreen: View {
    @State private var model: RecentlyDeletedModel
    @State private var deleting: RecentlyDeletedTrash.Item?

    init(services: AppServices) {
        _model = State(initialValue: RecentlyDeletedModel(services: services, trash: services.profile.recentlyDeleted))
    }

    var body: some View {
        List {
            ForEach(model.items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .lineLimit(2)
                    Text(model.origin(of: item))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.vertical, NoteRowContent.verticalInset)
                .swipeActions(edge: .leading) {
                    Button("Restore", systemImage: "arrow.uturn.backward") { Task { await model.restore(item) } }
                        .tint(.accentColor)
                }
                // Not `.destructive`, which takes the row away before the question is answered.
                .swipeActions(edge: .trailing) {
                    Button("Delete Now", systemImage: "trash") { deleting = item }
                        .tint(.red)
                }
            }
            if model.items.isEmpty {
                Text("What you delete waits here for 30 days.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Recently Deleted")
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
        .onAppear { model.load() }
    }
}
