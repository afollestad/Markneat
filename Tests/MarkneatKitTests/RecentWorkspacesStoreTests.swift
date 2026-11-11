import Foundation
import Testing

@testable import MarkneatKit

@MainActor
struct RecentWorkspacesStoreTests {
    @Test
    func listsFoldersMostRecentFirstWithoutRepeats() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL)
        let locations = (0..<12).map { FolderLocation(path: "/tmp/Folder\($0)", bookmark: Data()) }
        for location in locations {
            store.noteOpened(.folder(location))
        }
        store.noteOpened(.folder(locations[5]))
        store.noteOpened(.internal(.notes))

        let reloaded = RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL)
        #expect(reloaded.folders.count == RecentWorkspacesStore.limit)
        #expect(reloaded.folders.first == locations[5])
        #expect(reloaded.folders.dropFirst().first == locations[11])
        #expect(!reloaded.folders.contains(locations[0]))

        reloaded.remove(locations[5])
        #expect(reloaded.folders.first == locations[11])
        reloaded.clear()
        #expect(RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL).folders.isEmpty)
    }
}
