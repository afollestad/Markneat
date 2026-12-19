import Foundation
import MarkneatKit
import MarkneatWidgetData
import Testing

struct WidgetDataTests {
    private let scheme = "markneat-dev"

    @Test(arguments: [
        "Plan.md", "Trips/Kyoto & Osaka.md", "a+b=c?#d%20;.md", "Ünï cødé/文件.md", " lead/trail .md", ".drafts/Plan.md", "Wait... what.md"
    ])
    func openLinksRoundTripAnyPath(_ path: String) {
        let workspace = "folder:/Users/me/My Notes & Stuff"
        let link = WidgetLink.open(workspace: workspace, path: path)
        #expect(WidgetLink(url: link.url(scheme: scheme), scheme: scheme) == link)
    }

    @Test
    func newLinksRoundTripWithAndWithoutAWorkspace() {
        for link in [WidgetLink.new(workspace: nil), .new(workspace: "internal:notes")] {
            #expect(WidgetLink(url: link.url(scheme: scheme), scheme: scheme) == link)
        }
    }

    @Test
    func linksRefuseOtherSchemesAndActionsTheyCantRun() throws {
        let open = WidgetLink.open(workspace: "internal:notes", path: "Plan.md").url(scheme: scheme)
        #expect(WidgetLink(url: open, scheme: "markneat") == nil)
        #expect(WidgetLink(url: try #require(URL(string: "MARKNEAT-DEV://new")), scheme: scheme) == .new(workspace: nil))
        #expect(WidgetLink(url: try #require(URL(string: "markneat-dev://delete?path=Plan.md")), scheme: scheme) == nil)
        #expect(WidgetLink(url: try #require(URL(string: "markneat-dev://open?workspace=internal:notes")), scheme: scheme) == nil)
        #expect(WidgetLink(url: try #require(URL(string: "markneat-dev://open?path=Plan.md")), scheme: scheme) == nil)
    }

    @Test(arguments: ["", "/etc/hosts", "../.ssh/config", "Trips/../../x.md", "./Plan.md", "Trips//Plan.md"])
    func openLinksRefusePathsOutsideTheWorkspace(_ path: String) {
        let url = WidgetLink.open(workspace: "internal:notes", path: path).url(scheme: scheme)
        #expect(WidgetLink(url: url, scheme: scheme) == nil)
    }

    @Test
    func aMissingWorkspaceFallsBackToTheLastUsedThenTheFirst() {
        let notes = WidgetWorkspace(id: "internal:notes", name: "Notes")
        let work = WidgetWorkspace(id: "internal:work", name: "Work")
        let snapshot = WidgetSnapshot(workspaces: [notes, work], lastUsed: work.id)
        #expect(snapshot.workspace(notes.id) == notes)
        #expect(snapshot.workspace(nil) == work)
        #expect(snapshot.workspace("internal:gone") == work)
        #expect(WidgetSnapshot(workspaces: [notes, work], lastUsed: "internal:gone").workspace(nil) == notes)
        #expect(WidgetSnapshot().workspace(nil) == nil)
    }

    @Test
    func theFileIsWrittenOnlyWhenTheSnapshotChanges() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let file = WidgetSnapshotFile(url: try #require(profile.widgetSnapshotURL))
        var snapshot = WidgetSnapshot(
            workspaces: [WidgetWorkspace(id: "internal:notes", name: "Notes", recent: [WidgetNote(path: "Plan.md", name: "Plan")])],
            lastUsed: "internal:notes"
        )
        #expect(file.load() == nil)
        #expect(try file.save(snapshot))
        #expect(try !file.save(snapshot))
        #expect(file.load() == snapshot)

        snapshot.workspaces[0].recent[0].summary = "Flights and hotels"
        #expect(try file.save(snapshot))
        #expect(file.load() == snapshot)
    }

    @Test
    func aFileMissingNewerKeysStillDecodes() throws {
        let json = #"{"workspaces": [{"id": "internal:notes", "name": "Notes"}]}"#
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
        #expect(snapshot == WidgetSnapshot(workspaces: [WidgetWorkspace(id: "internal:notes", name: "Notes")]))
    }

    @Test
    func decodingKeepsWhatItCanRead() throws {
        let json = """
        {"lastUsed": 3, "workspaces": [{"id": "internal:notes", "recent": [{"path": "Plan.md", "name": "Plan"}], "pinned": "?"}]}
        """
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.lastUsed == nil)
        #expect(snapshot.workspaces == [WidgetWorkspace(id: "internal:notes", name: "", recent: [WidgetNote(path: "Plan.md", name: "Plan")])])
    }

    @Test
    func theEnvironmentNeedsBothKeys() {
        let both: [String: Any] = ["MarkneatAppGroup": "TEAM.com.example", "MarkneatURLScheme": "example"]
        #expect(WidgetEnvironment(info: both) == WidgetEnvironment(appGroup: "TEAM.com.example", urlScheme: "example"))
        #expect(WidgetEnvironment(info: both.filter { $0.key != "MarkneatURLScheme" }) == nil)
        #expect(WidgetEnvironment(info: both.merging(["MarkneatAppGroup": ""]) { $1 }) == nil)
        #expect(WidgetEnvironment(info: both.merging(["MarkneatURLScheme": ""]) { $1 }) == nil)
        #expect(WidgetEnvironment(info: nil) == nil)
    }
}
