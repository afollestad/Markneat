#if DEBUG
import Foundation
import ImageIO
@testable import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Demo mode runs only from each app's `run.sh --demo` and `screenshots.sh`, so these keep its seeding, and the scripts'
/// side of it, from breaking unnoticed.
@MainActor
struct DemoModeTests {
    /// Launch restores the seeded workspace, which opens the scene's file with its folders open in the sidebar.
    @Test(arguments: DemoScene.editorScenes)
    func eachSceneOpensItsFile(_ scene: DemoScene) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try DemoSeed.seed(scene, into: app.services)
        let file = try #require(scene.shownFile)

        app.services.router.restoreWindows()
        #expect(app.opened.workspaces == [.internal(.notes)])
        let window = await app.window(.internal(.notes))
        #expect(window.openFile == file)
        #expect(window.selectedPath == file)
        #expect(WorkspacePaths.ancestors(of: file).allSatisfy(window.isExpanded))
        try await waitUntil { window.document?.isTextLoaded == true }
        await window.deactivate()
    }

    @Test
    func theWatchsNotesSceneListsPinnedAndRecentNotes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try DemoSeed.seed(.notes, into: app.services)

        let browser = WorkspaceBrowser(workspace: .internal(.notes), services: app.services)
        await browser.activate()?.value
        try await waitUntil { browser.pinnedFiles().count == 2 && browser.recentFiles().count == 3 }
        #expect(browser.pinnedFiles().map(\.relativePath) == ["Travel/Kyoto.md", "Reading List.md"])
        #expect(browser.recentFiles().map(\.relativePath) == ["Recipes/Miso Soup.md", "Travel/Itinerary.md", "Journal/2026-11-09.md"])
        await browser.deactivate()
    }

    /// Every image the notes reference is there and decodes, or the rendered scenes show broken images.
    @Test
    func everyImageTheNotesShowIsThere() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let scene = try #require(DemoScene.allCases.first)
        try DemoSeed.seed(scene, into: app.services)
        let root = try #require(app.services.workspaces.directory(for: .notes))

        let notes = try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".md") }
        var images: [URL] = []
        for note in notes {
            let text = try String(contentsOf: root.appendingPathComponent(note), encoding: .utf8)
            let folder = root.appendingPathComponent(note).deletingLastPathComponent()
            images += text.matches(of: /!\[[^\]]*\]\(([^)\s]+)\)/).map { folder.appendingPathComponent(String($0.output.1)) }
        }
        #expect(!images.isEmpty)
        for image in images {
            let source = try #require(CGImageSourceCreateWithURL(image as CFURL, nil), "\(image.lastPathComponent) is missing")
            let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(decoded.width > 0 && decoded.height > 0)
        }
    }

    /// A demo starts without the default-app question, which would cover the window, or spelling marks under place names,
    /// and in the theme it was launched with.
    @Test
    func demoServicesStartQuietly() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let launch = try #require(DemoLaunch(arguments: ["Markneat", "-DemoScene", DemoScene.source.rawValue, "-DemoTheme", "dark"]))

        let services = DemoMode(launch: launch).makeServices(profile: profile, system: FakeSystem()).services
        #expect(profile.preferences.bool(forKey: DefaultAppPrompt.askedKey))
        #expect(!services.settings.settings.checksSpelling)
        #expect(services.settings.settings.theme == .dark)
        #expect(services.workspaceState.state(for: .internal(.notes)).selectedFile == DemoScene.source.shownFile)
    }

    /// The arguments `scripts/lib/demo.sh` and `scripts/desktop/screenshots.sh` pass, after the ones `open` adds.
    @Test
    func readsTheScriptsArguments() throws {
        let app = "/Applications/Markneat Demo.app/Contents/MacOS/Markneat"
        #expect(DemoLaunch(arguments: [app]) == nil)

        let following = try #require(DemoLaunch(arguments: [app, "-DemoScene", "source", "-ApplePersistenceIgnoreState", "YES"]))
        #expect(following.scene == .source)
        #expect(following.theme == nil)
        #expect(!following.isLocked)

        let locked = try #require(DemoLaunch(arguments: [app, "-DemoScene", "source", "-DemoTheme", "dark", "-DemoLocked", "YES"]))
        #expect(locked.theme == .dark)
        #expect(locked.isLocked)
    }

    /// Each app's `run.sh --demo` and `screenshots.sh` check scene names against `scripts/lib/demo.sh` and launch the
    /// copy it names; the Mac's `screenshots.sh` checks each capture's size against it.
    @Test
    func theScriptsAgreeWithTheApp() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: repo.appendingPathComponent("scripts/lib/demo.sh"), encoding: .utf8)
        func value(of variable: String) throws -> String {
            let line = try #require(script.split(separator: "\n").first { $0.hasPrefix("\(variable)=") })
            return String(line.dropFirst(variable.count + 1))
        }

        func scenes(_ variable: String) throws -> [DemoScene] {
            try value(of: variable).trimmingCharacters(in: CharacterSet(charactersIn: "()")).split(separator: " ").map { name in
                try #require(DemoScene(rawValue: String(name)))
            }
        }
        #expect(try scenes("demo_scenes") == DemoScene.editorScenes)
        #expect(try scenes("watch_demo_scenes") == DemoScene.watchScenes)
        #expect(Set(DemoScene.editorScenes + DemoScene.watchScenes) == Set(DemoScene.allCases))
        #expect(try value(of: "demo_bundle_id") == DemoLaunch.bundleIdentifier)
        #expect(try value(of: "demo_window_size") == "\(Int(DemoMode.windowSize.width))x\(Int(DemoMode.windowSize.height))")
    }
}
#endif
