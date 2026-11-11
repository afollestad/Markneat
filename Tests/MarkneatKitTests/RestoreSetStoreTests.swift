import Foundation
import Testing

@testable import MarkneatKit

@MainActor
struct RestoreSetStoreTests {
    @Test
    func recordsOpenWindowsButKeepsThemThroughQuit() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let docs = WorkspaceRef.folder(FolderLocation(path: "/tmp/Docs", bookmark: Data()))
        let store = RestoreSetStore(fileURL: profile.restoreSetURL)
        store.windowOpened(.internal(.notes))
        store.windowOpened(docs)
        store.windowOpened(.internal(.notes))
        store.windowClosed(.internal(.notes))
        #expect(RestoreSetStore(fileURL: profile.restoreSetURL).windows == [docs])

        store.windowOpened(.internal(.notes))
        store.beginTermination()
        store.windowClosed(docs)
        store.windowClosed(.internal(.notes))
        #expect(RestoreSetStore(fileURL: profile.restoreSetURL).windows == [docs, .internal(.notes)])
    }

    @Test
    func replacingTheSetKeepsOnlyWhatsOpenNow() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let docs = WorkspaceRef.folder(FolderLocation(path: "/tmp/Docs", bookmark: Data()))
        let store = RestoreSetStore(fileURL: profile.restoreSetURL)
        store.windowOpened(.internal(.notes))

        store.replace(with: [docs, docs])
        #expect(RestoreSetStore(fileURL: profile.restoreSetURL).windows == [docs])
    }

    @Test
    func movedFolderReplacesItsWindowInPlace() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let old = WorkspaceRef.folder(FolderLocation(path: "/tmp/Old", bookmark: Data()))
        let new = WorkspaceRef.folder(FolderLocation(path: "/tmp/New", bookmark: Data()))
        let store = RestoreSetStore(fileURL: profile.restoreSetURL)
        store.windowOpened(old)
        store.windowOpened(.internal(.notes))

        store.workspaceMoved(from: old, to: new)
        #expect(store.windows == [new, .internal(.notes)])
    }
}
