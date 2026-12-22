import MarkneatKit
import SwiftUI

/// The outline inspector (View ▸ Show Outline, ⌥⌘I): the open file's headings, indented by level, each taking the file
/// to its heading, listed in each app's own `table`, which asks for rows only as they show. It reads them again a
/// moment after each edit, and only while it shows (`OutlineList`).
package struct OutlinePane<Table: View>: View {
    let model: WorkspaceWindowModel
    let table: (_ headings: [OutlineHeading], _ jump: @escaping (OutlineHeading) -> Void) -> Table

    package init(
        model: WorkspaceWindowModel,
        @ViewBuilder table: @escaping (_ headings: [OutlineHeading], _ jump: @escaping (OutlineHeading) -> Void) -> Table
    ) {
        self.model = model
        self.table = table
    }

    package var body: some View {
        if let document = model.document, let session = document.session, session.phase == .ready, !session.isShut {
            OutlineList(document: document, session: session, model: model, table: table)
                // Each file's own: two files' generations can match, and the headings would never be read.
                .id(ObjectIdentifier(document))
        } else if model.document?.session?.phase == .loading {
            // A large file's start may already show; its headings come with the whole file.
            EmptyState(systemImage: "list.bullet.indent", title: "Opening…", message: "The headings show once the file has opened.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.document?.session?.isShut == true {
            EmptyState(systemImage: "list.bullet.indent", title: "No Outline", message: "Unlock this note to see its headings.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyState(systemImage: "list.bullet.indent", title: "No Outline", message: "Open a file to see its headings.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct OutlineList<Table: View>: View {
    let document: OpenDocument
    let session: DocumentSession
    let model: WorkspaceWindowModel
    let table: ([OutlineHeading], @escaping (OutlineHeading) -> Void) -> Table
    /// Whether the outline has read since it last showed: shown afresh, it reads at once; while it shows, it lets typing
    /// pause first.
    @State private var readsWhileShowing = false

    var body: some View {
        let headings = document.headings
        table(headings) { [model] heading in
            Task { await model.jump(to: heading) }
        }
        .overlay {
            if headings.isEmpty, document.hasReadHeadings {
                EmptyState(systemImage: "list.bullet.indent", title: "No Headings", message: "Headings in this file show here.")
            }
        }
        // Through `document`, which is observed: `contentGeneration` alone isn't, and an edit would never run this body.
        .task(id: OutlineReading(generation: session.document.map { _ in session.contentGeneration }, shows: model.showsOutline)) {
            // Hidden, it reads nothing: the inspector builds its content hidden too, and a large file's headings walk
            // every block.
            guard model.showsOutline else {
                readsWhileShowing = false
                return
            }
            let waiting = readsWhileShowing
            readsWhileShowing = true
            await document.refreshHeadings(waiting: waiting)
        }
    }
}

/// What the outline reads its headings again for: an edit, or showing.
private struct OutlineReading: Equatable {
    let generation: Int?
    let shows: Bool
}
