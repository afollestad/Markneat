import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// A file row's pill, name, summary, tasks, and tags, which each sidebar wraps in its own taps, drags, and menus.
package struct SidebarFileRowContent<Name: View>: View {
    let node: FileTreeNode
    let summary: FileSummary?
    let tags: FileTags?
    let mark: SharedMark?
    /// Shown dimmed after the name, in a list of notes from all over the workspace; `nil` in the tree.
    let folder: String?
    @ViewBuilder let name: Name

    package init(
        node: FileTreeNode,
        summary: FileSummary?,
        tags: FileTags?,
        mark: SharedMark?,
        folder: String?,
        @ViewBuilder name: () -> Name
    ) {
        self.node = node
        self.summary = summary
        self.tags = tags
        self.mark = mark
        self.folder = folder
        self.name = name()
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            // The pill centers on the name alone, in line with the folder toggles, never across both lines.
            HStack(spacing: SidebarRowMetrics.pillSpacing) {
                if let mark {
                    SidebarSharedPill(mark: mark)
                } else {
                    SidebarPill(tint: node.kind == .markdown ? .primary : .secondary) {
                        Image(systemName: node.kind == .markdown ? "text.alignleft" : "doc")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(BadgeTint(color: Color.primary.opacity(node.kind == .markdown ? 0.7 : 0.4)))
                    }
                    .accessibilityHidden(true)
                }
                name
                    // Shown only with Show All Files, and dimmed, since Markneat opens only Markdown.
                    .opacity(node.kind == .other ? 0.5 : 1)
                if let folder, !folder.isEmpty {
                    Text(folder)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .accessibilityLabel("in \(folder)")
                }
                Spacer(minLength: SidebarRowMetrics.trailingGap)
            }
            if let summary {
                SidebarRowSummary(summary: summary)
                    .padding(.leading, SidebarRowMetrics.pillWidth + SidebarRowMetrics.pillSpacing)
                SidebarRowTasks(summary: summary)
                    .padding(.leading, SidebarRowMetrics.pillWidth + SidebarRowMetrics.pillSpacing)
            }
            if let tags {
                SidebarRowTags(tags: tags)
                    .padding(.top, SidebarRowTags.gapAbove)
                    .padding(.leading, SidebarRowMetrics.pillWidth + SidebarRowMetrics.pillSpacing)
            }
        }
    }
}

private struct SidebarSharedPill: View {
    let mark: SharedMark
    @Environment(\.appAccent) private var accent

    var body: some View {
        let tint = isDetached ? Color.secondary : Color(platform: accent)
        SidebarPill(tint: tint) {
            Image(systemName: isDetached ? "person.2.slash.fill" : "person.2.fill")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(BadgeTint(color: tint))
        }
        .help(mark.label)
        .accessibilityElement()
        .accessibilityLabel(mark.label)
    }

    private var isDetached: Bool {
        if case .received(let note) = mark {
            return note.isDetached
        }
        return false
    }
}
