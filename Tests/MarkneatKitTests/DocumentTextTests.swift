import Foundation
import Testing

@testable import MarkneatKit

/// The document's text as find searches it and VoiceOver reads it, and the cache that keeps a long leaf's text between
/// VoiceOver's queries.
struct DocumentTextTests {
    /// Lines found through the cache, by halving its kept breaks, are the ones the text holds: each line break ends one.
    @Test
    func aLongLeafsLinesAreTheTextsLines() throws {
        let code = (0..<3_000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let document = MarkdownParser.parse(SourceBuffer("Intro.\n\n```\n\(code)\n```\n\nA \\\nbreak.\n"))
        #expect(document.leaves[1].summary.displayLength >= LeafTextCache.threshold)
        let text = DocumentText(document, cache: LeafTextCache())
        let whole = Array(text.string(in: 0..<text.length).utf16)
        var line = 0
        for offset in whole.indices {
            if offset.isMultiple(of: 97) || whole[offset] == 0x0A || whole[offset] == 0x2028 {
                #expect(text.line(containing: offset) == line)
                let range = try #require(text.range(ofLine: line))
                #expect(range.contains(offset))
                #expect(range.upperBound == whole.count || [0x0A, 0x2028].contains(whole[range.upperBound - 1]))
            }
            if whole[offset] == 0x0A || whole[offset] == 0x2028 {
                line += 1
            }
        }
        #expect(text.lineCount == line)
    }

    /// The last two long leaves read are kept, so a query across where one ends and the next starts, then reading back
    /// and forth there, reads each once; a third lets go of the one read longest ago.
    @Test
    func theCacheKeepsTheLastTwoLeavesRead() {
        let cache = LeafTextCache()
        var reads: [Int] = []
        func read(_ index: Int) {
            _ = cache.units(ofLeaf: index) {
                reads.append(index)
                return [UInt16(index)]
            }
        }
        for index in [1, 2, 1, 2, 1] {
            read(index)
        }
        #expect(reads == [1, 2])
        read(3)
        read(1)
        read(2)
        #expect(reads == [1, 2, 3, 2])
        cache.removeAll()
        read(1)
        #expect(reads == [1, 2, 3, 2, 1])
    }

    /// A leaf's line breaks are found once while its text is kept, and found afresh once it isn't.
    @Test
    func theCacheKeepsALeafsBreaksWithItsText() {
        let cache = LeafTextCache()
        var finds = 0
        func breaks(_ index: Int) -> [Int] {
            cache.breakOffsets(ofLeaf: index) {
                _ = cache.units(ofLeaf: index) { [0x0A] }
                finds += 1
                return [index]
            }
        }
        #expect(breaks(1) == [1])
        #expect(breaks(1) == [1])
        #expect(finds == 1)
        _ = cache.units(ofLeaf: 2) { [] }
        _ = cache.units(ofLeaf: 3) { [] }
        #expect(breaks(1) == [1])
        #expect(finds == 2)
    }

    @Test
    func matchesKeepToTheirBlockAndWords() {
        let text = DocumentText(MarkdownParser.parse(SourceBuffer("Cat catalog concat.\n\nCat\n")))
        func starts(_ target: String, _ options: NSString.CompareOptions, _ word: DocumentText.WordMatch) -> [Int] {
            text.matches(of: target, options: options, word: word).map(\.location)
        }
        #expect(starts("cat", .literal, .anywhere) == [4, 15])
        #expect(starts("cat", .caseInsensitive, .anywhere) == [0, 4, 15, 20])
        #expect(starts("cat", .caseInsensitive, .wordStart) == [0, 4, 20])
        #expect(starts("cat", .caseInsensitive, .wholeWord) == [0, 20])
        #expect(starts(".\nCat", .literal, .anywhere).isEmpty)
        let joined = DocumentText(MarkdownParser.parse(SourceBuffer("user_id id can't can 'can'\n")))
        #expect(joined.matches(of: "id", word: .wholeWord).map(\.location) == [8])
        #expect(joined.matches(of: "can", word: .wholeWord).map(\.location) == [11, 17, 22])
    }
}
