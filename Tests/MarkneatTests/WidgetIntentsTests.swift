import MarkneatTestSupport
import MarkneatWidgetData
@testable import MarkneatWidgetIntents
import Testing

// Serialized: the request handlers are process-wide.
@Suite(.serialized, .timeLimit(.minutes(1)))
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

    @Test
    @MainActor
    func aNoteWithTextWaitsForTheAppToBeReady() async throws {
        defer { NewNoteWithTextRequests.handler = nil }
        let writing = Task { try await NewNoteWithTextRequests.write("Buy milk", in: "internal:notes") }
        try await waitUntil { !NewNoteWithTextRequests.waiting.isEmpty }

        NewNoteWithTextRequests.handler = { text, key in WrittenNote(name: text, workspace: key ?? "") }

        #expect(try await writing.value == WrittenNote(name: "Buy milk", workspace: "internal:notes"))
    }

    @Test
    @MainActor
    func theIntentHandsItsTextAndWorkspaceToTheAppButNotBlankText() async throws {
        defer { NewNoteWithTextRequests.handler = nil }
        var asked: [String] = []
        NewNoteWithTextRequests.handler = { text, key in
            asked.append("\(text) in \(key ?? "last used")")
            return WrittenNote(name: text, workspace: "Notes")
        }
        let intent = NewNoteWithTextIntent()
        intent.text = "Buy milk"
        intent.workspace = WorkspaceEntity(id: "internal:notes", name: "Notes")

        _ = try await intent.perform()
        intent.workspace = .lastUsed
        _ = try await intent.perform()
        intent.text = " \n"
        await #expect(throws: (any Error).self) { try await intent.perform() }

        #expect(asked == ["Buy milk in internal:notes", "Buy milk in last used"])
    }
}
