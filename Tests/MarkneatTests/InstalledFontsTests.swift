import CoreText
import Foundation
@testable import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Observation
import Synchronization
import Testing

@testable import Markneat

/// Fonts installed or removed while the app runs: Settings lists them again, and windows build their theme again.
@MainActor
struct InstalledFontsTests {
    /// A family installed while the app runs joins the pickers once macOS says the fonts changed: the lists are read
    /// again rather than kept as first read, and a view showing them shows them again.
    @Test(.enabled(if: canInstall, "installed on this Mac, or not shipped"))
    func aFamilyInstalledWhileRunningJoinsThePickers() async throws {
        // Terminal's own copy, which macOS ships but doesn't install; registered for this process only, and CoreText
        // says so as it does for any install.
        let url = URL(fileURLWithPath: Self.terminalFont)
        let fonts = InstalledFonts()
        #expect(!fonts.choices(including: .system).contains(.family("SF Mono")))
        let changed = Mutex(false)
        withObservationTracking {
            _ = fonts.choices(including: .system)
        } onChange: {
            changed.withLock { $0 = true }
        }
        try #require(CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil))
        defer { CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil) }
        try await waitUntil { fonts.choices(including: .system).contains(.family("SF Mono")) }
        #expect(changed.withLock { $0 })
        #expect(fonts.title(for: .family("SF Mono")) == "SF Mono")
        #expect(fonts.title(for: .family("Nope Sans 404")) == "Nope Sans 404 (Not Installed)")
    }

    private nonisolated static let terminalFont = "/System/Applications/Utilities/Terminal.app/Contents/Resources/Fonts/SF-Mono-Regular.otf"

    /// Whether Terminal's copy is there to install, and SF Mono isn't installed already.
    private nonisolated static var canInstall: Bool {
        // CoreText's list, safe off the main thread, where test traits are read.
        FileManager.default.fileExists(atPath: terminalFont) && !(CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).contains("SF Mono")
    }

    @Test
    func codeChoicesAreTheFixedPitchFamilies() {
        let choices = InstalledFonts().codeChoices(including: .system)
        #expect(choices.contains(.family("Menlo")))
        #expect(!choices.contains(.family("Helvetica")))
    }

    /// A window's rendered view is handed a theme built again, whose families resolve among the fonts installed now.
    @Test
    func aWindowBuildsItsThemeAgainAsFontsChange() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = await app.window(.internal(.notes), sourceMode: false)
        let changed = Mutex(false)
        withObservationTracking {
            _ = model.editorTheme(accent: .systemRed)
        } onChange: {
            changed.withLock { $0 = true }
        }
        app.fontChanges.post(name: InstalledFonts.changeNotice, object: nil)
        #expect(changed.withLock { $0 })
    }
}
