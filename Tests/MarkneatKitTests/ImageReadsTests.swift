import Foundation
import MarkneatKit
import MarkneatTestSupport
import Testing

@Suite
@MainActor
struct ImageReadsTests {
    @Test
    func webImagesTakeNoCookies() async {
        let body = Data("image".utf8)
        let host = TestImageHost(serving: body)
        defer { host.remove() }

        let read = await ImageReads.remoteData(host.url("a.png"), limit: 100)

        #expect(read == .body(body))
        #expect(!host.allowedCookies)
    }
}
