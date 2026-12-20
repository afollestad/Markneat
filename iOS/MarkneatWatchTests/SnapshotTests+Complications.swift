import MarkneatWidgetData
import MarkneatWidgets
import SwiftUI
import Testing
import WidgetKit

/// The complications, each in its size on a 46mm watch.
extension SnapshotTests {
    @Test func complicationNotes() throws {
        try assertWatchSnapshot(
            VStack(spacing: 12) {
                complication(.accessoryRectangular, NoteAccessoryView(entry: Self.complicationEntry, list: .recent))
                complication(.accessoryRectangular, NoteAccessoryView(entry: Self.complicationEntry, list: .pinned))
                // As the wrist drops.
                complication(.accessoryRectangular, NoteAccessoryView(entry: Self.complicationEntry, list: .recent))
                    .redacted(reason: .privacy)
            }
        )
    }

    @Test func complicationsWithNothingToShow() throws {
        let empty = NotesEntry(workspace: WidgetWorkspace(id: "internal:notes", name: "Notes"), scheme: "markneat")
        try assertWatchSnapshot(
            VStack(spacing: 12) {
                complication(.accessoryRectangular, NoteAccessoryView(entry: empty, list: .recent))
                complication(.accessoryRectangular, NoteAccessoryView(entry: empty, list: .pinned))
                complication(.accessoryRectangular, NoteAccessoryView(entry: NotesEntry(workspace: nil, scheme: nil), list: .recent))
            }
        )
    }

    @Test func complicationNewNote() throws {
        try assertWatchSnapshot(
            VStack(spacing: 12) {
                complication(.accessoryCircular, NewNoteWidgetView(entry: Self.complicationEntry, family: .accessoryCircular))
                complication(.accessoryCorner, NewNoteWidgetView(entry: Self.complicationEntry, family: .accessoryCorner))
                complication(.accessoryInline, NewNoteWidgetView(entry: Self.complicationEntry, family: .accessoryInline))
            }
        )
    }

    private func complication(_ family: WidgetFamily, _ view: some View) -> some View {
        let size = Self.complicationSize(family)
        return view
            .frame(width: size.width, height: size.height)
            .border(.gray.opacity(0.4))
    }

    private static func complicationSize(_ family: WidgetFamily) -> CGSize {
        switch family {
        case .accessoryRectangular: CGSize(width: 192, height: 76)
        case .accessoryCircular: CGSize(width: 50, height: 50)
        case .accessoryCorner: CGSize(width: 48, height: 48)
        default: CGSize(width: 192, height: 20)
        }
    }

    private static let complicationEntry = NotesEntry(
        workspace: WidgetWorkspace(
            id: "internal:notes",
            name: "Notes",
            recent: [
                WidgetNote(path: "Trips/Lisbon.md", name: "Lisbon.md", summary: "Flights, the apartment near Alfama, and a list of places to eat.")
            ],
            pinned: [
                WidgetNote(path: "Groceries.md", name: "Groceries.md", summary: "Eggs, flour, coffee, and something for Sunday's dinner.")
            ]
        ),
        scheme: "markneat"
    )
}
