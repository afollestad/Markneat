import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKitMac

struct DownloadMarkTests {
    @Test
    func aMarkedFileIsQuarantined() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("a", to: "a.terminal")
        #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties == nil)

        DownloadMark.add(to: file)

        let marked = URL(fileURLWithPath: file.path)
        #expect(try marked.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "a")
    }
}
