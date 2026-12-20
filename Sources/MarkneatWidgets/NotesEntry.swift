import AppIntents
import Foundation
import MarkneatWidgetData
import MarkneatWidgetIntents
import WidgetKit

/// What a widget shows: its workspace as the app last listed it.
public struct NotesEntry: TimelineEntry, Sendable {
    public let date: Date
    /// `nil` until the app has written its workspaces, or in a build that can't share them.
    public let workspace: WidgetWorkspace?
    /// The workspace the widget was set to, `nil` for the last used, which a new note's link names: a workspace since
    /// deleted shows the last used, where the app then makes the note too.
    public let key: String?
    /// The links' scheme; `nil` makes the widget link nowhere.
    public let scheme: String?

    public init(date: Date = .now, workspace: WidgetWorkspace?, key: String? = nil, scheme: String?) {
        self.date = date
        self.workspace = workspace
        self.key = key
        self.scheme = scheme
    }

    func url(_ link: WidgetLink) -> URL? {
        scheme.map(link.url(scheme:))
    }

    func url(opening note: WidgetNote) -> URL? {
        workspace.flatMap { url(.open(workspace: $0.id, path: note.path)) }
    }

    /// Stand-in notes for before the app has written any.
    static let sample = NotesEntry(
        workspace: WidgetWorkspace(
            id: "",
            name: "Notes",
            recent: [
                WidgetNote(path: "Groceries.md", name: "Groceries.md", summary: "Eggs, flour, and coffee for the weekend."),
                WidgetNote(path: "Trip.md", name: "Trip.md", summary: "Train times and the cabin's address."),
                WidgetNote(path: "Ideas.md", name: "Ideas.md", summary: "A garden bench from the old fence.")
            ],
            pinned: [
                WidgetNote(path: "Reading List.md", name: "Reading List.md", summary: "Three novels and a cookbook."),
                WidgetNote(path: "Trip.md", name: "Trip.md", summary: "Train times and the cabin's address.")
            ]
        ),
        scheme: nil
    )
}

/// Reads `widgets.json` each time WidgetKit asks; the app reloads the widgets whenever it writes, so the timeline never
/// refreshes itself.
struct NotesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NotesEntry {
        .sample
    }

    func snapshot(for configuration: WorkspaceWidgetIntent, in context: Context) async -> NotesEntry {
        let entry = entry(for: configuration)
        return context.isPreview && entry.workspace == nil ? .sample : entry
    }

    func timeline(for configuration: WorkspaceWidgetIntent, in context: Context) async -> Timeline<NotesEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    #if os(watchOS)
    /// What a watch face lists to pick from: one of each widget per workspace.
    func recommendations() -> [AppIntentRecommendation<WorkspaceWidgetIntent>] {
        WorkspaceQuery.choices(in: WidgetEnvironment.main?.loadSnapshot()).map { workspace in
            let intent = WorkspaceWidgetIntent()
            intent.workspace = workspace
            return AppIntentRecommendation(intent: intent, description: workspace.name)
        }
    }
    #endif

    private func entry(for configuration: WorkspaceWidgetIntent) -> NotesEntry {
        let environment = WidgetEnvironment.main
        let key = configuration.workspace?.key
        return NotesEntry(workspace: environment?.loadSnapshot()?.workspace(key), key: key, scheme: environment?.urlScheme)
    }
}
