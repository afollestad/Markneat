import MarkneatWidgetData
import MarkneatWidgets
import SwiftUI
import Testing
import WidgetKit

/// The widgets' views, each in its family's size on the Mac, inside the margins WidgetKit gives them.
extension SnapshotTests {
    @Test
    @MainActor
    func widgetRecentNotes() {
        for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
            assertBothAppearances(
                widget(NotesWidgetView(entry: Self.widgetEntry, list: .recent, family: family)),
                size: Self.widgetSize(family),
                testName: "widgetRecentNotes-\(family)"
            )
        }
    }

    @Test
    @MainActor
    func widgetPinnedNotes() {
        assertBothAppearances(
            widget(NotesWidgetView(entry: Self.widgetEntry, list: .pinned, family: .systemMedium)),
            size: Self.widgetSize(.systemMedium)
        )
    }

    /// Shorter than any family: iPhone's type fits fewer rows than the Mac's.
    @Test
    @MainActor
    func widgetDropsTheRowsThatDontFit() throws {
        let workspace = try #require(Self.widgetEntry.workspace)
        let summarized = NotesEntry(
            workspace: WidgetWorkspace(id: workspace.id, name: workspace.name, recent: workspace.recent.filter { $0.summary != nil }),
            scheme: "markneat"
        )
        assertBothAppearances(
            widget(NotesWidgetView(entry: summarized, list: .recent, family: .systemMedium)),
            size: CGSize(width: 364, height: 130)
        )
    }

    @Test
    @MainActor
    func widgetsWithNothingToShow() {
        let empty = NotesEntry(workspace: WidgetWorkspace(id: "internal:notes", name: "Notes"), scheme: "markneat")
        assertBothAppearances(
            widget(NotesWidgetView(entry: empty, list: .pinned, family: .systemSmall)),
            size: Self.widgetSize(.systemSmall),
            testName: "widgetsWithNothingToShow-pinned"
        )
        assertBothAppearances(
            widget(NotesWidgetView(entry: NotesEntry(workspace: nil, scheme: nil), list: .recent, family: .systemMedium)),
            size: Self.widgetSize(.systemMedium),
            testName: "widgetsWithNothingToShow-noSnapshot"
        )
    }

    @Test
    @MainActor
    func widgetNewNote() {
        assertBothAppearances(
            widget(NewNoteWidgetView(entry: Self.widgetEntry, family: .systemSmall)),
            size: Self.widgetSize(.systemSmall)
        )
    }

    private static let widgetEntry = NotesEntry(
        workspace: WidgetWorkspace(
            id: "internal:notes",
            name: "Notes",
            recent: [
                WidgetNote(path: "Trips/Lisbon.md", name: "Lisbon.md", summary: "Flights, the apartment near Alfama, and a list of places to eat."),
                WidgetNote(path: "Groceries.md", name: "Groceries.md", summary: "Eggs, flour, coffee, and something for Sunday's dinner."),
                WidgetNote(path: "Untitled.md", name: "Untitled.md"),
                WidgetNote(path: "Garden.md", name: "Garden.md", summary: "Tomatoes go in after the last frost; move the mint."),
                WidgetNote(path: "Books.md", name: "Books.md", summary: "Three novels and a cookbook to borrow."),
                WidgetNote(path: "Work/Standup.md", name: "Standup.md", summary: "Release notes, the sync bug, and Friday's demo."),
                WidgetNote(path: "Recipes/Bread.md", name: "Bread.md", summary: "Overnight dough, 75% water.")
            ],
            pinned: [
                WidgetNote(path: "Books.md", name: "Books.md", summary: "Three novels and a cookbook to borrow."),
                WidgetNote(path: "Trips/Lisbon.md", name: "Lisbon.md", summary: "Flights, the apartment near Alfama, and a list of places to eat.")
            ]
        ),
        scheme: "markneat"
    )

    /// The Mac's sizes, which iOS's differ from by a few points.
    private static func widgetSize(_ family: WidgetFamily) -> CGSize {
        switch family {
        case .systemSmall: CGSize(width: 170, height: 170)
        case .systemMedium: CGSize(width: 364, height: 170)
        default: CGSize(width: 364, height: 382)
        }
    }

    private func widget(_ content: some View) -> some View {
        content
            .padding(16)
            .background(.background)
    }
}
