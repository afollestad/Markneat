import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// A folder or a note in a list, which opens it, renames or deletes it from a swipe, and pins or locks a note.
struct NodeRow: View {
    let browser: WorkspaceBrowser
    let node: FileTreeNode
    let act: (FileAction) -> Void

    var body: some View {
        row
            // Not `.destructive`, which takes the row away before the question is answered.
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash") { act(.delete(node.relativePath)) }
                    .tint(.red)
                Button("Rename", systemImage: "pencil") { act(.rename(node)) }
            }
    }

    @ViewBuilder
    private var row: some View {
        if node.kind == .folder {
            NavigationLink(value: BrowserPlace.folder(node.relativePath)) {
                Label(node.name, systemImage: "folder")
            }
        } else {
            let summary = browser.summary(for: node)
            let isPinned = browser.isPinned(node.relativePath)
            NavigationLink(value: BrowserPlace.note(node.relativePath)) {
                NoteRowLabel(name: node.name, summary: summary, tags: browser.tags(for: node))
            }
            .task(id: node) {
                if let summary {
                    await browser.watch(summary)
                }
            }
            .swipeActions(edge: .leading) {
                Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
                    browser.setPinned(!isPinned, node.relativePath)
                }
                .tint(.orange)
                if browser.canChangeLock(of: node.relativePath) {
                    let isLocked = summary?.isLocked == true
                    Button(isLocked ? "Remove Lock" : "Lock", systemImage: isLocked ? "lock.open" : "lock") {
                        act(isLocked ? .removeLock(node.relativePath) : .lock(node.relativePath))
                    }
                    .tint(.blue)
                }
            }
        }
    }
}

/// A note's title, excerpt, tasks, and tags, apart from the models.
struct NoteRowContent: View {
    let name: String
    let excerpt: String?
    let tasks: TaskProgress
    let tags: [String]
    var isLocked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Self.title(of: name))
                    .lineLimit(2)
                if isLocked {
                    Image(systemName: "lock.fill")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Locked")
                }
            }
            if let excerpt {
                Text(excerpt)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if tasks.total > 0 {
                Label("\(tasks.done)/\(tasks.total)", systemImage: tasks.done == tasks.total ? "checkmark.square" : "square")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(tasks.done) of \(tasks.total) \(tasks.total == 1 ? "task" : "tasks") done")
            }
            if !tags.isEmpty {
                TagPillsLine(tags: tags)
                    .font(.footnote)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, Self.verticalInset)
    }

    /// The list's own row inset leaves a row's last line, and a pill's fill, close to the card's edge.
    static let verticalInset: CGFloat = 4

    /// The watch lists only Markdown files and folders, so a note's extension says nothing.
    static func title(of name: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        return stem.isEmpty ? name : stem
    }

    static func excerpt(of summary: FileSummary) -> String? {
        if case .text(let text) = summary.state {
            return text
        }
        return nil
    }
}

/// Holds the row's summary and tags, which the tag index keeps only while a row does, so their changes redraw it.
private struct NoteRowLabel: View {
    let name: String
    let summary: FileSummary?
    let tags: FileTags?

    var body: some View {
        NoteRowContent(
            name: name,
            excerpt: summary.flatMap(NoteRowContent.excerpt),
            tasks: summary?.tasks ?? .none,
            tags: tags?.tags ?? [],
            isLocked: summary?.isLocked == true
        )
    }
}
