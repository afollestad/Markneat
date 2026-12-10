import Foundation
import Testing

@testable import MarkneatKit

struct SharedMediaTests {
    struct Case: Sendable {
        let markdown: String
        let path: String
        let expected: Set<String>
    }

    static let cases = [
        Case(markdown: "![A](a.png)", path: "Trip/Plan.md", expected: ["trip/a.png"]),
        Case(markdown: "![A](Media/My%20Map.PNG)", path: "Trip/Plan.md", expected: ["trip/media/my map.png"]),
        Case(markdown: "<img src=\"./Media/b.png\">", path: "Plan.md", expected: ["media/b.png"]),
        Case(markdown: "![A](Media/../a.png)", path: "Trip/Plan.md", expected: ["trip/a.png"]),
        Case(markdown: "![A](../a.png)", path: "Trip/Plan.md", expected: []),
        Case(markdown: "![A](../../a.png)", path: "Plan.md", expected: []),
        Case(markdown: "![A](/tmp/a.png) ![B](https://example.com/b.png)", path: "Plan.md", expected: []),
        Case(markdown: "[A](a.png)", path: "Plan.md", expected: [])
    ]

    @Test(arguments: cases)
    func mediaAtOrBelowTheNotesFolder(_ test: Case) {
        let root = URL(fileURLWithPath: "/workspaces/Notes", isDirectory: true)
        #expect(SharedMedia.paths(shownBy: SourceBuffer(bytes: Array(test.markdown.utf8)), at: test.path, in: root) == test.expected)
    }
}
