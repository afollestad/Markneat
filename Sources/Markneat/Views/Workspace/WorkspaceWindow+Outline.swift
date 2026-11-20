import MarkneatEditor
import MarkneatKit
import SwiftUI

/// The outline inspector (View ▸ Show Outline, ⌥⌘I): the open file's headings, indented by level, each taking the file
/// to its heading. It reads them again a moment after each edit.
struct OutlinePane: View {
    let model: WorkspaceWindowModel

    var body: some View {
        if let document = model.document, let session = document.session, session.phase == .ready {
            OutlineList(document: document, session: session, model: model)
                // Each file's own: two files' generations can match, and the headings would never be read.
                .id(ObjectIdentifier(document))
        } else if model.document?.session?.phase == .loading {
            // A large file's start may already show; its headings come with the whole file.
            CompactEmptyState(systemImage: "list.bullet.indent", title: "Opening…", message: "The headings show once the file has opened.") {
                EmptyView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            CompactEmptyState(systemImage: "list.bullet.indent", title: "No Outline", message: "Open a file to see its headings.") {
                EmptyView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct OutlineList: View {
    let document: OpenDocument
    let session: DocumentSession
    let model: WorkspaceWindowModel

    var body: some View {
        let headings = document.headings
        // The shallowest heading sits at the edge, so a file of `##` sections doesn't start indented.
        let top = headings.map(\.level).min() ?? 1
        List {
            Section("Outline") {
                ForEach(headings) { heading in
                    // A button, so the keyboard and VoiceOver can take it too.
                    Button {
                        Task { await model.jump(to: heading) }
                    } label: {
                        OutlineRow(heading: heading, indent: CGFloat(heading.level - top) * OutlineRow.indentPerLevel)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if headings.isEmpty {
                CompactEmptyState(systemImage: "list.bullet.indent", title: "No Headings", message: "Headings in this file show here.") {
                    EmptyView()
                }
            }
        }
        .task(id: session.contentGeneration) {
            await document.refreshHeadings(waiting: true)
        }
    }
}

private struct OutlineRow: View, Equatable {
    static let indentPerLevel: CGFloat = 12

    let heading: OutlineHeading
    let indent: CGFloat

    var body: some View {
        Text(heading.title.isEmpty ? "Untitled Heading" : heading.title)
            .fontWeight(heading.level <= 2 ? .semibold : .regular)
            .foregroundStyle(heading.title.isEmpty ? .secondary : .primary)
            .lineLimit(1)
            .padding(.leading, indent)
            .help(heading.title)
            .accessibilityLabel("\(heading.title.isEmpty ? "Untitled Heading" : heading.title), heading level \(heading.level)")
    }
}
