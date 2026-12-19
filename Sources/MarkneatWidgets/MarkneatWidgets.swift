import AppIntents
import MarkneatWidgetIntents
import SwiftUI
import WidgetKit

// The system keeps a placed widget or control by its `kind`, so renaming one removes it.

public struct RecentNotesWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "RecentNotes", intent: WorkspaceWidgetIntent.self, provider: NotesProvider()) { entry in
            InFamily { family in
                switch family {
                #if os(iOS)
                case .accessoryRectangular:
                    LatestNoteAccessoryView(entry: entry)
                #endif
                default:
                    NotesWidgetView(entry: entry, list: .recent, family: family)
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Recent Notes")
        .description("The notes you opened last in a workspace.")
        .supportedFamilies(Self.families)
    }

    #if os(iOS)
    private static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular]
    #else
    private static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
    #endif
}

public struct PinnedNotesWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "PinnedNotes", intent: WorkspaceWidgetIntent.self, provider: NotesProvider()) { entry in
            InFamily { family in
                NotesWidgetView(entry: entry, list: .pinned, family: family)
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Pinned Notes")
        .description("The notes you pinned in a workspace.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

public struct NewNoteWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NewNote", intent: WorkspaceWidgetIntent.self, provider: NotesProvider()) { entry in
            InFamily { family in
                NewNoteWidgetView(entry: entry, family: family)
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("New Note")
        .description("Starts a note in a workspace.")
        .supportedFamilies(Self.families)
    }

    #if os(iOS)
    private static let families: [WidgetFamily] = [.systemSmall, .accessoryCircular]
    #else
    private static let families: [WidgetFamily] = [.systemSmall]
    #endif
}

/// Control Center's, and on iOS the Action button's, New Note.
public struct NewNoteControl: ControlWidget {
    public init() {}

    public var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "NewNoteControl", intent: NewNoteControlIntent.self) { configuration in
            ControlWidgetButton(action: NewNoteIntent(workspace: configuration.workspace)) {
                Label("New Note", systemImage: "square.and.pencil")
            }
        }
        .displayName("New Note")
        .description("Starts a note in a Markneat workspace.")
    }
}

/// The widget's family, which only a view inside the widget can read, in Markneat's accent: WidgetKit tints a widget with
/// the system's.
private struct InFamily<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let content: (WidgetFamily) -> Content

    var body: some View {
        content(family)
            .tint(Color("AccentColor"))
    }
}
