import Foundation
import Testing

@testable import MarkneatKit

@Suite
struct CarriedRangeTests {
    struct Reload: Sendable, CustomTestStringConvertible {
        let name: String
        /// Texts with the range marked in them: `|` at a caret, or either side of a selection.
        let old: String
        let new: String

        var testDescription: String { name }
    }

    @Test(arguments: [
        Reload(name: "Changed above", old: "One.\n\nT|wo.\n", new: "One, longer.\n\nT|wo.\n"),
        Reload(name: "Changed below", old: "One|.\n\nTwo.\n", new: "One|.\n\nTwo, longer.\n"),
        Reload(name: "Changed above and below", old: "One.\n\nT|wo.\n\nThree.\n", new: "New.\n\nOne.\n\nT|wo.\n\n3.\n"),
        Reload(name: "Added after a line's end", old: "One.|\n\nTwo.\n", new: "One.|\n\nNew.\n\nTwo.\n"),
        Reload(name: "Added after the last line's end", old: "One.\n\nTwo.|\n", new: "One.\n\nTwo.|\n\nNew.\n"),
        Reload(name: "Added after a last line with no ending", old: "One.\n\nTwo.|", new: "One.\n\nTwo.|\n\nNew."),
        Reload(name: "Its line changed before it", old: "One.\n\nSay foo |bar.\n\nLast.\n", new: "1.\n\nPlease say foo |bar.\n\nLast one.\n"),
        Reload(name: "Its line changed after it", old: "One.\n\nSay |foo bar.\n\nLast.\n", new: "1.\n\nSay |foo.\n\nLast one.\n"),
        Reload(name: "Its line gone", old: "One.\n\nT|wo.\n\nThree.\n", new: "One.\n|\nThree.\n"),
        Reload(name: "Its line replaced", old: "One.\n\nT|wo.\n\nThree.\n", new: "One.\n\nNew.\n|\nThree.\n"),
        Reload(name: "Its item gone", old: "- first\n- se|cond\n- third\n", new: "- first\n|- third\n"),
        Reload(name: "Its item replaced", old: "- first\n- se|cond\n- third\n", new: "- first\n- something else|\n- third\n"),
        Reload(name: "A repeated item gone", old: "- Rest\n- Run\n- Rest|\n- Sit\n", new: "- Rest\n- Run\n|- Sit\n"),
        Reload(name: "Its task ticked and moved", old: "- [ ] 買う\n- [ ] 牛乳|\n- [ ] 卵\n- [ ] 茶\n", new: "- [ ] 買う\n- [ ] 卵\n- [ ] 茶\n- [x] 牛乳|\n"),
        Reload(name: "The next item moved above it", old: "- a\n- b|\n- c\n- d\n", new: "- a\n- c\n- b|\n- d\n"),
        Reload(name: "Added above, the one below gone", old: "One.\n\nT|wo.\n\n3.\n\nEnd.\n", new: "One.\n\nNew.\n\nT|wo.\n\nEnd.\n"),
        Reload(name: "The paragraph above its blank line moved", old: "One.\n|\nTwo.\n\n3.\n", new: "Two.\n\nOne.\n|\n3.\n"),
        Reload(name: "The list of its empty item moved", old: "- a\n- |\n\nTwo.\n\n3.\n", new: "Two.\n\n3.\n\n- a\n- |\n"),
        Reload(name: "Added above its blank line, the one below gone", old: "One.\n\nTwo.\n|\n3.\n\nEnd.\n", new: "One.\n\nNew.\n\nTwo.\n|\nEnd.\n"),
        Reload(name: "Its empty item filled in, one added elsewhere", old: "- a\n- |\n\nB\n- b\n", new: "- a\n- c|\n\nB\n- b\n- \n"),
        Reload(name: "A list renumbered above", old: "1. apples\n2. bread|\n3. cheese\n", new: "1. milk\n2. apples\n3. bread|\n4. cheese\n"),
        Reload(name: "A list renumbered down", old: "1. apples\n2. bread\n3. ch|eese\n4. dill\n", new: "1. bread\n2. ch|eese\n3. dill\n"),
        Reload(name: "A list of like items renumbered", old: "1. Week 1\n2. Week 2|\n3. Week 3\n", new: "1. New\n2. Week 1\n3. Week 2|\n4. Week 3\n"),
        Reload(name: "A repeated item renumbered", old: "1. Stir\n2. Add flour\n3. Stir|\n", new: "1. Heat\n2. Stir\n3. Add flour\n4. Stir|\n"),
        Reload(name: "An item gone, the rest renumbered", old: "1. a\n2. b|\n3. c\n4. d\n\nEnd.\n", new: "1. a\n|2. c\n3. d\n\nEnd.\n"),
        Reload(name: "A like item added after a changed one", old: "- Set 1: 10 reps|\n", new: "- Set 1: 12 reps|\n- Set 2: 10 reps\n"),
        Reload(name: "An item renumbered and changed", old: "1. Bun\n2. Milk|\n3. Tea\n", new: "1. Jam\n2. Bun\n3. Milk, two|\n4. Salt\n5. Tea\n"),
        Reload(name: "Lines starting with numbers", old: "10 reps\n20 reps|\n", new: "15 reps\n25 reps|\n"),
        Reload(name: "Lines starting with dates", old: "2.12. Run|\n1.12. Run\n", new: "3.12. Run\n2.12. Run|\n1.12. Run\n"),
        Reload(name: "A quoted list renumbered", old: "> 1. Week 1\n> 2. Week 2|\n", new: "> 1. New\n> 2. Week 1\n> 3. Week 2|\n"),
        Reload(name: "A repeated task ticked", old: "- [ ] Rest\n- [ ] Run\n- [ ] Rest|\n", new: "- [x] Rest\n- [x] Run\n- [x] Rest|\n"),
        Reload(name: "Tasks ticked together", old: "- [ ] a\n- [ ] b|\n- [ ] c\n", new: "- [x] a\n- [x] b|\n- [x] c\n"),
        Reload(name: "Its line changed, one added after", old: "- a\n- b|\n- c\n", new: "- a\n- bb|\n- new\n- c\n"),
        Reload(name: "Added after a last blank line", old: "One.\n\n|", new: "One.\n\nTwo.\n\nThree.\n|"),
        Reload(name: "The last line gone", old: "One.\nTwo.|", new: "One.|"),
        Reload(name: "Front matter changed", old: "---\ntitle: A\n---\nT|wo.\n", new: "---\ntitle: B\ntags: [c]\n---\nT|wo.\n"),
        Reload(name: "Everything gone", old: "One.\n\nT|wo.\n", new: "|"),
        Reload(name: "Written into an empty file", old: "|", new: "One.\n|"),
        Reload(name: "A selection in a line", old: "One.\n\nSay |foo| bar.\n", new: "1.\n\nPlease say |foo| bar.\n"),
        Reload(name: "A selection over lines", old: "One.\n\nT|wo.\n\nThr|ee.\n", new: "1.\n\nT|wo.\n\nThr|ee.\n\nFour.\n"),
        Reload(name: "A selection changed inside", old: "One.\n\nT|wo.\n\nThr|ee.\n", new: "1.\n\nTwo.\n\nNew.\n\nThr|ee.\n"),
        Reload(name: "A selection over a renumbered list", old: "1. a|a\n2. b|b\n3. cc\n", new: "1. new\n2. aa\n3. b|b\n4. cc\n"),
        Reload(name: "A selection over items swapped", old: "- |first one\n- second one|\n", new: "- second one!|\n- first one!\n"),
        Reload(name: "A selection gone", old: "One.\n\n|Two.|\n\nThree.\n", new: "One.\n|\nThree.\n")
    ])
    func aRangeStaysWithItsLines(_ reload: Reload) {
        let (old, new) = (Self.marked(reload.old), Self.marked(reload.new))
        #expect(CarriedRange.carry(old.range, fromFile: old.text, to: new.text) == new.range)
    }

    @Test
    func filesPastTellingApartKeepWhatTheirEndsShare() {
        func file(_ word: String, first: String) -> String {
            first + (0..<LineMerge.maximumDifference).map { "\n\(word) \($0)" }.joined() + "\nLast."
        }
        let (old, new) = (file("Old", first: "One."), file("New", first: "One."))
        let end = NSRange(location: old.utf16.count - 3, length: 0)
        #expect(CarriedRange.carry(NSRange(location: 2, length: 0), fromFile: old, to: new) == NSRange(location: 2, length: 0))
        #expect(CarriedRange.carry(end, fromFile: old, to: new) == NSRange(location: new.utf16.count - 3, length: 0))
    }

    private static func marked(_ text: String) -> (text: String, range: NSRange) {
        let parts = text.components(separatedBy: "|")
        let length = parts.count > 2 ? parts[1].utf16.count : 0
        return (parts.joined(), NSRange(location: parts[0].utf16.count, length: length))
    }
}
