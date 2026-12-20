import SwiftUI
import WidgetKit

/// The New Note widget, which starts a note at its workspace's root as ⌘N does.
public struct NewNoteWidgetView: View {
    let entry: NotesEntry
    let family: WidgetFamily

    public init(entry: NotesEntry, family: WidgetFamily) {
        self.entry = entry
        self.family = family
    }

    public var body: some View {
        content.widgetURL(entry.url(.new(workspace: entry.key)))
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        #if !os(macOS)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "square.and.pencil")
                    .font(.title2)
                    .accessibilityLabel(accessibilityLabel)
            }
        #endif
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: "square.and.pencil")
                .font(.title2)
                .widgetLabel("New Note")
                .accessibilityLabel(accessibilityLabel)
        case .accessoryInline:
            Label("New Note", systemImage: "square.and.pencil")
                .accessibilityLabel(accessibilityLabel)
        #endif
        default:
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: "square.and.pencil")
                    .font(.title)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Text("New Note")
                    .font(.headline)
                Text(entry.workspace?.name ?? "Markneat")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var accessibilityLabel: String {
        entry.workspace.map { "New Note in \($0.name)" } ?? "New Note"
    }
}
