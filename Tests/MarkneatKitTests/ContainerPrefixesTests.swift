import Foundation
import Testing

@testable import MarkneatKit

@Suite
struct ContainerPrefixesTests {
    @Test(arguments: [
        (0, "0. "), (9, "9. "), (10, "10. "), (99, "99. "), (100, "100. "), (999_999_999, "999999999. ")
    ])
    func orderedMarkersWriteTheirNumber(_ number: Int, _ expected: String) {
        let marker = ListMarker.ordered(start: 1, number: number, delimiter: UInt8(ascii: "."))
        let path = ContainerPath([.listItem(item(marker, indent: expected.utf8.count))])
        #expect(String(utf8: ContainerPrefixes.firstLine(path, opening: 0)) == expected)
        #expect(ContainerPrefixes.width(of: marker) == expected.utf8.count - 1)
    }

    @Test(arguments: zip(
        [(2, nil), (5, nil), (8, nil), (1, nil), (2, false), (4, true)] as [(Int, Bool?)],
        ["- ", "-    ", "   -    ", "- ", "- [ ] ", "-   [x] "]
    ))
    func markersFillTheirContentIndent(_ item: (indent: Int, task: Bool?), _ expected: String) {
        #expect(bullet(indent: item.indent, task: item.task, blank: false) == expected)
    }

    @Test(arguments: zip([(2, nil), (4, nil), (9, nil), (2, false)] as [(Int, Bool?)], ["-", "  -", "   -", "- [ ] "]))
    func emptyItemsMarkersMoveRight(_ item: (indent: Int, task: Bool?), _ expected: String) {
        #expect(bullet(indent: item.indent, task: item.task, blank: true) == expected)
    }

    @Test
    func onlyOpeningFramesWriteTheirMarkers() {
        let ordered = ListMarker.ordered(start: 1, number: 12, delimiter: UInt8(ascii: ")"))
        let path = ContainerPath([
            .quote(id: 1), .listItem(item(ordered, indent: 4)), .listItem(item(.bullet(UInt8(ascii: "*")), indent: 2))
        ])
        let lines = (0...3).map { String(utf8: ContainerPrefixes.firstLine(path, opening: $0)) }
        #expect(lines == ["> 12) * ", "> 12) * ", ">     * ", ">       "])
        var written = Array("before ".utf8)
        ContainerPrefixes.appendFirstLine(path, opening: 1, to: &written)
        #expect(String(utf8: written) == "before > 12) * ")
    }

    private func bullet(indent: Int, task: Bool?, blank: Bool) -> String {
        let path = ContainerPath([.listItem(item(.bullet(UInt8(ascii: "-")), indent: indent, task: task))])
        return String(utf8: ContainerPrefixes.firstLine(path, opening: 0, blank: blank))
    }

    private func item(_ marker: ListMarker, indent: Int, task: Bool? = nil) -> ListItemFrame {
        ListItemFrame(itemID: 1, listID: 2, marker: marker, task: task, contentIndent: indent, isTight: true)
    }
}
