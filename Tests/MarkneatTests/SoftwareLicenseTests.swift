import Foundation
@testable import MarkneatAppCore
import Testing

@Suite("Software licenses")
struct SoftwareLicenseTests {
    /// A bump of the package can change its license, or add a section to it.
    @Test
    func swiftCmarksLicenseIsItsPackagesForTheCodeThatShips() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let license = try String(contentsOf: repo.appendingPathComponent(".build/checkouts/swift-cmark/COPYING"), encoding: .utf8)
        let rule = "\n\n-----\n\n"
        let shipped = license.components(separatedBy: rule).filter { section in
            !["in normalize.py", "(test/spec.txt)", "in test/ is"].contains { section.contains($0) }
        }
        #expect(SoftwareLicense.swiftCmark.text == shipped.joined(separator: rule))
    }

    @Test
    func paragraphsKeepEveryWord() {
        let text = "Copyright (c) 2014\n\nRedistribution and\nuse:\n\n    * Keep this\n      notice."
        let license = SoftwareLicense(name: "Library", text: text)
        #expect(license.paragraphs == ["Copyright (c) 2014", "Redistribution and use:", "* Keep this notice."])
    }
}
