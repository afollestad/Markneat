import MarkneatWidgetData
import SwiftUI
import WidgetKit

/// Which of a workspace's notes a widget lists.
public enum NoteList: Sendable {
    case recent
    case pinned

    func notes(in workspace: WidgetWorkspace) -> [WidgetNote] {
        switch self {
        case .recent: workspace.recent
        case .pinned: workspace.pinned
        }
    }

    var symbol: String {
        switch self {
        case .recent: "clock"
        case .pinned: "pin"
        }
    }

    var title: String {
        switch self {
        case .recent: "Recent Notes"
        case .pinned: "Pinned Notes"
        }
    }

    var emptyText: String {
        switch self {
        case .recent: "No recent notes"
        case .pinned: "Pin notes in the sidebar to keep them here"
        }
    }

    /// `emptyText` for an accessory's one line.
    var shortEmptyText: String {
        switch self {
        case .recent: "No recent notes"
        case .pinned: "No pinned notes"
        }
    }
}

// watchOS has no home screen families.
#if !os(watchOS)
/// A Recent Notes or Pinned Notes widget, for a home screen or desktop family.
public struct NotesWidgetView: View {
    let entry: NotesEntry
    let list: NoteList
    let family: WidgetFamily

    public init(entry: NotesEntry, list: NoteList, family: WidgetFamily) {
        self.entry = entry
        self.list = list
        self.family = family
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let workspace = entry.workspace {
                let notes = list.notes(in: workspace)
                if notes.isEmpty {
                    message(list.emptyText)
                } else {
                    // A family's limit fits the Mac's type; iPhone's larger type, or a larger Dynamic Type size, fits
                    // fewer, so rows go until the rest fit rather than one being cut off at the edge.
                    ViewThatFits(in: .vertical) {
                        ForEach(Array((1...min(rowLimit, notes.count)).reversed()), id: \.self) { count in
                            rows(notes.prefix(count))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            } else {
                message("Open Markneat to see your notes here")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // A small widget takes one link for the whole of it.
        .widgetURL(family == .systemSmall ? firstLink : nil)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: list.symbol)
                .foregroundStyle(.tint)
                .accessibilityLabel(list.title)
            Text(entry.workspace?.name ?? "Markneat")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .accessibilityElement(children: .combine)
    }

    private func rows(_ notes: ArraySlice<WidgetNote>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notes) { note in
                row(note)
            }
        }
    }

    @ViewBuilder
    private func row(_ note: WidgetNote) -> some View {
        let content = VStack(alignment: .leading, spacing: 1) {
            Text(note.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let summary = note.summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(family == .systemSmall ? 4 : 1)
                    .privacySensitive()
            }
        }
        if family != .systemSmall, let url = entry.url(opening: note) {
            // Plain, or the Mac draws a link's text in the link color; the row's width, or only its text takes a tap.
            Link(destination: url) {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .multilineTextAlignment(.center)
    }

    private var rowLimit: Int {
        switch family {
        case .systemSmall: 1
        case .systemMedium: 3
        default: 8
        }
    }

    private var firstLink: URL? {
        entry.workspace.flatMap { list.notes(in: $0).first }.flatMap(entry.url(opening:))
    }
}
#endif

#if !os(macOS)
/// The list's first note on the Lock Screen or a watch face, its summary hidden while the device is locked or the wrist
/// is down.
public struct NoteAccessoryView: View {
    let entry: NotesEntry
    let list: NoteList

    public init(entry: NotesEntry, list: NoteList) {
        self.entry = entry
        self.list = list
    }

    public var body: some View {
        let note = entry.workspace.flatMap { list.notes(in: $0).first }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: list.symbol)
                    .foregroundStyle(.tint)
                    .accessibilityLabel(list.title)
                Text(note?.name ?? (entry.workspace == nil ? "Open Markneat" : list.shortEmptyText))
                    .lineLimit(1)
            }
            .font(.headline)
            .widgetAccentable()
            if let summary = note?.summary {
                Text(summary)
                    .lineLimit(2)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(note.flatMap(entry.url(opening:)))
    }
}
#endif
