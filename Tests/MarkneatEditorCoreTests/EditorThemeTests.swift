import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditorCore

@Suite
struct EditorThemeTests {
    @Test(arguments: [FontChoice.system, .newYork])
    func listNumbersAreAllOneWidth(_ font: FontChoice) {
        let theme = EditorTheme(bodyFont: font)
        let widths = Set((1...9).map { ("\($0)." as NSString).size(withAttributes: [.font: theme.markerFont]).width })
        #expect(widths.count == 1)
        #expect(theme.markerFont.familyName == theme.bodyFont.familyName)
    }
}
