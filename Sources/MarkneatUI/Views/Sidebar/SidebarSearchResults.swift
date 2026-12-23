import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// What the sidebar's search found, in place of the files while the field holds something: each file with matches,
/// and under it each match on its line, which opens the file with the match selected.
package struct SidebarSearchResults: View {
    let model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
        let results = model.searchResults
        List {
            ForEach(results) { result in
                Section {
                    ForEach(result.matches) { match in
                        // A button, so the keyboard and VoiceOver can take it too.
                        Button {
                            Task { await model.openSearchMatch(match, in: result) }
                        } label: {
                            SidebarSearchMatchRow(match: match, accent: accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    SidebarSearchFileHeader(result: result)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if results.isEmpty {
                if model.isSearching {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Searching")
                } else if model.tagFilters.isEmpty {
                    EmptyState(
                        systemImage: "magnifyingglass",
                        title: "No Results",
                        message: "No Markdown file in this workspace holds that text."
                    )
                } else {
                    EmptyState(
                        systemImage: "magnifyingglass",
                        title: "No Results",
                        message: model.tagFilters.count == 1
                            ? "No note tagged “\(model.tagFilters[0])” holds that text."
                            : "No note carrying all of these tags holds that text."
                    ) {
                        Button("Clear Filters") { model.clearTagFilters() }
                    }
                }
            }
        }
    }
}

/// A file's name, its folder, and how many matches it has.
private struct SidebarSearchFileHeader: View, Equatable {
    let result: WorkspaceSearchResult

    var body: some View {
        let folder = WorkspacePaths.parent(of: result.path)
        HStack(spacing: 6) {
            Text((result.path as NSString).lastPathComponent)
                .lineLimit(1)
            if !folder.isEmpty {
                Text(folder)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            Text(result.isTruncated ? "\(result.matches.count)+" : "\(result.matches.count)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel(result.isTruncated ? "More than \(result.matches.count) matches" : "\(result.matches.count) matches")
        }
        .tooltipOnly(result.path)
    }
}

/// One match: its line, the match in bold.
private struct SidebarSearchMatchRow: View, Equatable {
    let match: WorkspaceSearchMatch
    let accent: PlatformColor

    var body: some View {
        Text(Self.highlighted(match.preview, range: match.highlight, color: Color(platform: accent)))
            .font(.callout)
            .lineLimit(2)
            .help("Line \(match.line + 1)")
            .accessibilityHint("Line \(match.line + 1)")
    }

    /// `preview` with the UTF-16 `range` bold and in `color`.
    static func highlighted(_ preview: String, range: Range<Int>, color: Color) -> AttributedString {
        var attributed = AttributedString(preview)
        let nsRange = NSRange(location: range.lowerBound, length: range.count)
        if let stringRange = Range(nsRange, in: preview),
           let lower = AttributedString.Index(stringRange.lowerBound, within: attributed),
           let upper = AttributedString.Index(stringRange.upperBound, within: attributed) {
            attributed[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            attributed[lower..<upper].foregroundColor = color
        }
        return attributed
    }
}
