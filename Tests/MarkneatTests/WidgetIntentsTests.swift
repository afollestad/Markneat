import MarkneatWidgetData
@testable import MarkneatWidgetIntents
import Testing

@Suite(.timeLimit(.minutes(1)))
struct WidgetIntentsTests {
    @Test
    func theWorkspaceChoicesAreLastUsedThenTheAppsOwn() {
        let snapshot = WidgetSnapshot(
            workspaces: [WidgetWorkspace(id: "internal:notes", name: "Notes"), WidgetWorkspace(id: "folder:/Users/me/Work", name: "Work")],
            lastUsed: "folder:/Users/me/Work"
        )

        let choices = WorkspaceQuery.choices(in: snapshot)

        #expect(choices.map(\.name) == ["Last Used", "Notes", "Work"])
        #expect(choices.map(\.key) == [nil, "internal:notes", "folder:/Users/me/Work"])
        #expect(WorkspaceQuery.choices(in: nil).map(\.name) == ["Last Used"])
    }

    @Test
    func aDeletedWorkspaceStaysChosenAndShowsAsLastUsed() {
        let snapshot = WidgetSnapshot(workspaces: [WidgetWorkspace(id: "internal:notes", name: "Notes")])

        let found = WorkspaceQuery.entities(for: ["internal:notes", "folder:/gone"], in: snapshot)

        #expect(found.map(\.name) == ["Notes", "Last Used"])
        #expect(found.map(\.key) == ["internal:notes", "folder:/gone"])
    }

    @Test
    @MainActor
    func aNoteRequestedBeforeTheAppIsReadyWaitsForIt() {
        defer { NewNoteRequests.handler = nil }
        var made: [String?] = []

        NewNoteRequests.request("internal:notes")
        NewNoteRequests.handler = { made.append($0) }
        NewNoteRequests.request(nil)

        #expect(made == ["internal:notes", nil])
    }
}
