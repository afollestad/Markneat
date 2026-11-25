import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// The document's text at its edges as VoiceOver reads and sets it: characters many units long, and places an assistive
/// app asks for inside one.
extension EditorWindowTests {
    /// A character reads whole wherever in it VoiceOver asks, however many units it runs to: a letter under a stack of
    /// accents, an emoji sequence, and each flag in a run of them, whose halves pair from where the run starts.
    @Test
    func longCharactersReadWhole() throws {
        let accents = "x" + String(repeating: "\u{301}", count: 40)
        let family = "👩🏽‍👩🏽‍👧🏽‍👦🏽"
        let flags = String(repeating: "🇺🇸🇬🇧🇫🇷", count: 4)
        let editing = Editing("Accents \(accents) end.\n\nA \(family) family.\n\nFlags: \(flags) end.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        func expectWhole(_ characters: [String], inLeaf leafIndex: Int) {
            let leafText = text.text(ofLeaf: leafIndex) as NSString
            var location = leafText.range(of: characters.joined()).location
            for character in characters {
                let whole = NSRange(location: text.start(ofLeaf: leafIndex) + location, length: character.utf16.count)
                for offset in whole.location..<NSMaxRange(whole) {
                    #expect(canvas.accessibilityRange(for: offset) == whole, "\(character) at \(offset)")
                }
                location += character.utf16.count
            }
        }
        expectWhole([accents], inLeaf: 0)
        expectWhole([family], inLeaf: 1)
        expectWhole(flags.map(String.init), inLeaf: 2)
        // A space beside them is its own.
        #expect(canvas.accessibilityRange(for: text.start(ofLeaf: 1) + 1) == NSRange(location: text.start(ofLeaf: 1) + 1, length: 1))
    }

    /// A place an assistive app sets inside a character never splits it, so text put in there doesn't (an emoji's halves
    /// would save as two U+FFFDs); one moved a unit at a time steps over it either way, a range set afresh takes it whole.
    @Test
    func placesSetInsideACharacterKeepItWhole() throws {
        let editing = Editing("x😀y\n\ne\u{301}z\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        editing.place(0, 0)
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 0))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 3))
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 0))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 1))
        canvas.setAccessibilitySelectedText("q")
        #expect(editing.markdown == "xq😀y\n\ne\u{301}z\n")
        // A selection grown a unit takes the emoji; shrunk a unit, it lets it go.
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 1))
        #expect(canvas.accessibilitySelectedTextRange() == NSRange(location: 2, length: 2))
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 2, length: 1))
        #expect(canvas.accessibilitySelectedTextRange() == NSRange(location: 2, length: 0))
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 4, length: 0))
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 3, length: 1))
        #expect(canvas.accessibilitySelectedTextRange() == NSRange(location: 2, length: 2))
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 3, length: 1))
        #expect(canvas.accessibilitySelectedTextRange() == NSRange(location: 4, length: 0))
        // From inside the emoji to between the second block's letter and its accent.
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 3, length: 4))
        #expect(canvas.accessibilitySelectedTextRange() == NSRange(location: 2, length: 6))
        canvas.setAccessibilitySelectedText("w")
        #expect(editing.markdown == "xqwz\n")
    }
}
