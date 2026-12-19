import Foundation
import Testing

struct QuickLookPreviewTests {
    /// App Store validation refuses an embedded extension whose versions differ from the app's, and iOS finds the
    /// principal class only in the module the Xcode target names, which also names the executable.
    @Test func appEmbedsAMarkdownPreviewExtension() throws {
        let url = try #require(Bundle.main.builtInPlugInsURL?.appendingPathComponent("MarkneatQuickLookPreview.appex"))
        let preview = try #require(Bundle(url: url))

        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            #expect(preview.object(forInfoDictionaryKey: key) as? String == Bundle.main.object(forInfoDictionaryKey: key) as? String)
        }
        let attributes = try #require(preview.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])
        let executable = try #require(preview.object(forInfoDictionaryKey: "CFBundleExecutable") as? String)
        #expect((attributes["NSExtensionPrincipalClass"] as? String)?.hasPrefix(executable + ".") == true)
    }
}
