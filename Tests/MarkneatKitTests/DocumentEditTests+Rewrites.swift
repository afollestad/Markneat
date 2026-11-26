import Foundation
import Testing

@testable import MarkneatKit

/// A rewrite handed back as plain text (Writing Tools'), put in word by word: what comes back as it was keeps its styles,
/// and what changed goes in as text typed over it would.
extension DocumentEditTests {
    /// What a rewrite of `markdown`'s text, all of it, as `rewrite` around no kept text, writes, and whether it went in
    /// and reads back.
    private struct Rewritten {
        let written: String
        let replaced: Bool
        let readsBack: Bool
    }

    private func rewritten(_ markdown: String, to rewrite: String) -> Rewritten {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let text = DocumentText(document)
        let replaced = document.replaceText(in: 0..<(text.length - 1), with: rewrite, keeping: [])
        return Rewritten(written: written(document), replaced: replaced, readsBack: readsBack(document))
    }

    /// Words a rewrite keeps keep their styles and links, with the new words around them plain.
    @Test
    func aRewriteKeepsTheStylesOfWordsItKeeps() {
        let markdown = "This is **very important** and *nice*, see [the docs](https://x.com).\n"
        let result = rewritten(markdown, to: "This is really very important and quite nice; read the docs.")
        #expect(result.replaced && result.readsBack)
        #expect(result.written == "This is really **very important** and quite *nice*; read [the docs](https://x.com).\n")
    }

    /// A word a rewrite replaces takes the style of the one it replaces where it alone stands between words both share
    /// (or an end), as typed over it, punctuation beside it changed too or not, or an apostrophe put in it (Proofread's
    /// fix). Where more words changed between shared ones, nothing pins one word to another: the styles there go, as with
    /// one replacement of all the text, never onto words the author didn't style, nor cut to part of a link.
    @Test
    func aReplacedWordTakesItsStyle() {
        #expect(rewritten("A **b** c.\n", to: "X b z.").written == "X **b** z.\n")
        #expect(rewritten("You **dont** skip [its](u) daily *email*.\n", to: "You don't skip it's daily e-mail.").written
            == "You **don't** skip [it's](u) daily *e-mail*.\n")
        #expect(rewritten("Run `make` now.\n", to: "Please run make right now.").written == "Please run `make` right now.\n")
        #expect(rewritten("*Very nice*, really.\n", to: "Very lovely really.").written == "*Very lovely* really.\n")
        let docs = rewritten("See [docs](https://x.com) now.\n", to: "See the documentation now.")
        #expect(docs.written == "See [the documentation](https://x.com) now.\n")
        let markdown = "This is **very important** and *nice*, see [the docs](https://x.com). Their are some typos hear.\n"
        let rewrite = "This matter is quite significant and welcome; consult the documentation. A few typos appear here."
        let result = rewritten(markdown, to: rewrite)
        #expect(result.readsBack)
        let expected = "This matter is **quite significant** and welcome; consult the documentation. A few typos appear here.\n"
        #expect(result.written == expected)
        let back = "This is very important and nice, see the docs. Their are some typos hear."
        #expect(rewritten(expected, to: back).written == "This is **very important** and nice, see the docs. Their are some typos hear.\n")
        // More words changed than one between shared ones: no style goes from one word to another, none is cut.
        #expect(rewritten("A **b** c.\n", to: "X y z.").written == "X y z.\n")
        #expect(rewritten("This is **really** important.\n", to: "This matters a lot.").written == "This matters a lot.\n")
        let guide = rewritten("Please read [our guide](https://x.com) first.\n", to: "Please start with the setup page.")
        #expect(guide.written == "Please start with the setup page.\n")
        let explain = rewritten("See [the docs](https://x.com), which explain it.\n", to: "See the documentation that explains it.")
        #expect(explain.written == "See the documentation that explains it.\n")
        #expect(rewritten("**Important:** back up first.\n", to: "Back up first.").written == "Back up first.\n")
        // Words put in place of a style's closing mark go outside it, as typed there.
        let note = rewritten("**Note:** run the tests first.\n", to: "Note that you should run the tests first.")
        #expect(note.written == "**Note** that you should run the tests first.\n")
        #expect(rewritten("**Step 1:** open the app.\n", to: "Step 1 is to open the app.").written == "**Step 1** is to open the app.\n")
        // Words moved stand for none: their block goes in as one replacement, a style over one going to no other.
        let swapped = rewritten("Use [Safari](https://apple.com/safari) or Chrome to open it.\n", to: "Use Chrome or Safari to open it.")
        #expect(swapped.written == "Use Chrome or Safari to open it.\n")
        let moved = rewritten("Ship on **macOS**, and soon on iOS.\n", to: "Ship on iOS soon, and on macOS today.")
        #expect(moved.written == "Ship on iOS soon, and on macOS today.\n")
        let reordered = rewritten("See [the docs](https://d.com), then the FAQ.\n", to: "See the FAQ, then the docs.")
        #expect(reordered.written == "See the FAQ, then the docs.\n")
        let nested = rewritten("Use [**Safari** browser](https://s.com) or Chrome.\n", to: "Use Chrome browser or Safari.")
        #expect(nested.written == "Use Chrome browser or Safari.\n")
        // A word recased (a sentence's first, words put before it) is still the word it was, and keeps its style.
        let never = rewritten("**Never** share your password.\n", to: "You should never share your password.")
        #expect(never.written == "You should **never** share your password.\n")
        let download = rewritten("[Download](https://d.com) the app today.\n", to: "You can download the app today.")
        #expect(download.written == "You can [download](https://d.com) the app today.\n")
        let recasedSwap = rewritten("[Docs](https://docs.x.com) and examples help.\n", to: "Examples and docs help.")
        #expect(recasedSwap.written == "Examples and docs help.\n")
        let twice = rewritten("**Run** it. **Run** again.\n", to: "Now run it, run again.")
        #expect(twice.written == "Now **run** it, **run** again.\n")
        #expect(rewritten("*Quickly* run the tests.\n", to: "Run the tests quickly.").written == "Run the tests quickly.\n")
    }

    /// A change to part of a block whose range starts or ends inside a style (Proofread's fix beside a link, a selection
    /// that ends in bold) goes in as one replacement of the range would, `HEAD`'s way: no style is taken in past it.
    @Test(arguments: [
        ("Read [the setup guide](https://x.com)first.\n", "guidefirst", "guide first"),
        ("You can **not always** win.\n", "can not", "cannot"),
        ("See **the full setup guide** for details.\n", "guide for details", "instructions to learn more")
    ])
    func aChangeToPartOfAStyleGoesInAsOneReplacement(markdown: String, old: String, new: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let text = DocumentText(document)
        let found = (text.string(in: 0..<text.length) as NSString).range(of: old)
        var whole = document
        let start = DocumentPosition(index: 0, offset: found.location)
        _ = whole.replaceText(from: start, to: DocumentPosition(index: 0, offset: NSMaxRange(found)), with: new)
        let replaced = document.replaceText(in: found.location..<NSMaxRange(found), with: new, keeping: [])
        #expect(replaced)
        #expect(written(document) == written(whole))
    }

    /// Text kept inside a style (a code span or an image in a link) stays as it is, however the words around it change:
    /// no change is widened across it.
    @Test
    func aRewriteAroundTextKeptInAStyleKeepsIt() {
        var code = MarkdownParser.parse(SourceBuffer("See [the `make` docs](https://x.com) for help.\n"))
        let codeText = DocumentText(code)
        #expect(codeText.string(in: 0..<codeText.length) == "See the make docs for help.\n")
        let rewrote = code.replaceText(in: 0..<27, with: "Read the make guide to learn more.", keeping: [8..<12])
        #expect(rewrote)
        #expect(written(code).contains("`make`"))
        #expect(readsBack(code))
        var image = MarkdownParser.parse(SourceBuffer("[![icon](i.png) Download the app](https://x.com) for macOS.\n"))
        let imageText = DocumentText(image)
        let length = imageText.length - 1
        let rewroteImage = image.replaceText(in: 0..<length, with: "\u{FFFC} Get the Mac version.", keeping: [0..<1])
        #expect(rewroteImage)
        #expect(written(image).contains("![icon](i.png)"))
        #expect(readsBack(image))
    }

    /// Kept text a rewrite could hold as plain text (a code span's), found again in the replacement before the next kept text
    /// is: which occurrence is the code isn't known, and the change goes in as one replacement a piece (as before), no
    /// style spread over the words between.
    @Test
    func keptTextFoundTwiceGoesInAsBefore() {
        var document = MarkdownParser.parse(SourceBuffer("Try go; then [`go` run it](https://x.com) quickly.\n"))
        let text = DocumentText(document)
        #expect(text.string(in: 0..<text.length) == "Try go; then go run it quickly.\n")
        let replaced = document.replaceText(in: 0..<31, with: "Try go, and then go run it quickly.", keeping: [13..<15])
        #expect(replaced)
        #expect(written(document) == "Try [`go`](https://x.com), and then go run it quickly.\n")
        // A code span of marks alone, too.
        var dash = MarkdownParser.parse(SourceBuffer("Use a dash - or [a `-` flag](https://x.com) here.\n"))
        let dashText = DocumentText(dash)
        #expect(dashText.string(in: 0..<dashText.length) == "Use a dash - or a - flag here.\n")
        let dashed = dash.replaceText(in: 0..<30, with: "Use a dash - or a single - flag here.", keeping: [18..<19])
        #expect(dashed)
        #expect(written(dash) == "Use a dash [`-`](https://x.com) or a single - flag here.\n")
    }

    /// Struck text a rewrite reaches goes as one replacement of its block would drop it (rewritten words a strike went
    /// over would show struck, saying the sentence otherwise); struck text left as it was, or a word fixed alone, keeps
    /// its strike.
    @Test
    func aRewriteReachingStruckTextDropsTheStrike() {
        #expect(rewritten("Deadline: ~~Friday~~ Monday.\n", to: "Deadline: next Monday.").written == "Deadline: next Monday.\n")
        // Struck text no change reaches stays struck, where it was.
        #expect(rewritten("Another update: the build is ~~not~~ passing.\n", to: "Another update: the build is not passing yet.").written
            == "Another update: the build is ~~not~~ passing yet.\n")
        var fixed = MarkdownParser.parse(SourceBuffer("It was ~~teh~~ old plan.\n"))
        let didFix = fixed.replaceText(in: 7..<10, with: "the", keeping: [])
        #expect(didFix)
        #expect(written(fixed) == "It was ~~the~~ old plan.\n")
        // A block going in whole for its strike still counts its words: one moved from another block is a move there too.
        var moved = MarkdownParser.parse(SourceBuffer("Send the report to [Anna](mailto:anna@x.com) today.\n\nBob reviews it ~~Friday~~ Monday.\n"))
        let movedText = DocumentText(moved)
        let rewrote = moved.replaceText(
            in: 0..<(movedText.length - 1), with: "Send the report to Bob today.\nAnna reviews it Friday Monday.", keeping: [30..<31]
        )
        #expect(rewrote)
        #expect(written(moved) == "Send the report to Bob today.\n\nAnna reviews it Friday Monday.\n")
    }

    /// A bare link rewritten into words goes in as one change of the link, as typed over: it keeps the address it had,
    /// not one its text showed partway through.
    @Test
    func aBareLinkRewrittenIntoWordsKeepsItsAddress() {
        #expect(rewritten("Visit https://x.com now.\n", to: "Visit our site now.").written == "Visit [our site](https://x.com) now.\n")
    }

    /// A typo fixed inside a bare link by a rewrite of the text around it too is an edit of the link alone, which
    /// follows its text: one link, to the address it now shows.
    @Test
    func aRewriteFixingABareLinkKeepsItWhole() throws {
        let result = rewritten("Visit https://exmaple.com today.\n", to: "Go to https://example.com, today!")
        #expect(result.replaced && result.readsBack)
        #expect(result.written == "Go to <https://example.com>, today!\n")
    }

    /// Text replaced across blocks with a line for each goes in a line a block, as it did before the word diff, each
    /// block keeping its kind and containers, rather than diffed into a break moved into another block (a paragraph
    /// turned into the heading above it, a quote's text out of the quote).
    @Test
    func aRewriteAcrossBlocksKeepsThem() {
        #expect(rewritten("# a b c\n\nd\n", to: "x\ny z w").written == "# x\n\ny z w\n")
        #expect(rewritten("a b c\n\n> d\n", to: "x\ny z w").written == "x\n\n> y z w\n")
        let heading = "# Project Update for the Team\n\nWe shipped the new search feature last week.\n"
        let rewrite = "Team Project Update\nLast week, we shipped the new search feature to all users."
        #expect(rewritten(heading, to: rewrite).written == "# Team Project Update\n\nLast week, we shipped the new search feature to all users.\n")
    }

    /// A paragraph Writing Tools puts before another, the break kept between blocks matched as its own, is other text
    /// for the block it lands in: none of that block's styles go onto its words.
    @Test
    func aParagraphAddedBeforeAnotherTakesNoStyles() {
        var document = MarkdownParser.parse(SourceBuffer("See [docs](https://x.com) now.\n\nBye.\n"))
        let text = DocumentText(document)
        #expect(text.string(in: 0..<text.length) == "See docs now.\nBye.\n")
        let replaced = document.replaceText(in: 0..<18, with: "Hi there all.\nSee docs now.\nBye.", keeping: [13..<14])
        #expect(replaced)
        #expect(written(document) == "Hi there all.\n\nSee docs now.\n\nBye.\n")
        // Sharing a word (`The`) with the block it's set against changes nothing: lines added, pieces go in whole.
        var shared = MarkdownParser.parse(SourceBuffer("The [docs](https://x.com) cover setup.\n\nBye.\n"))
        let added = shared.replaceText(in: 0..<26, with: "The guide below helps.\nThe docs cover setup.\nBye.", keeping: [21..<22])
        #expect(added)
        #expect(written(shared) == "The guide below helps.\n\nThe docs cover setup.\n\nBye.\n")
    }

    /// The comparison is word by word: between shared words, one changed word and the marks beside it paired off from
    /// either end, more changed words one change; past its limit, the whole changed middle is one change.
    @Test
    func wordDiffFindsTheChangedWords() {
        func hunks(_ old: String, _ new: String) -> [String] {
            let (before, after) = (Array(old.utf16), Array(new.utf16))
            return WordDiff.hunks(from: before, to: after).map { hunk in
                String(decoding: before[hunk.old], as: UTF16.self) + "→" + String(decoding: after[hunk.new], as: UTF16.self)
            }
        }
        #expect(hunks("the quick brown fox", "the slow brown fox") == ["quick→slow"])
        #expect(hunks("a b c d", "x y c z") == ["a b→x y", "d→z"])
        #expect(hunks("you dont see", "you don't see") == ["dont→don't"])
        #expect(hunks("Important: back up", "Back up") == ["Important: →", "back→Back"])
        #expect(hunks("Docs are here", "The docs are here") == ["→The ", "Docs→docs"])
        // Only words are compared case folded: a recased mark (a circled letter) is changed where it stands.
        #expect(hunks("x \u{24B6} \u{24B7} y", "x \u{24D0} \u{24D1} y") == ["\u{24B6}→\u{24D0}", "\u{24B7}→\u{24D1}"])
        #expect(hunks("a b", "x y") == ["a b→x y"])
        #expect(hunks("nice, see", "welcome; see") == ["nice→welcome", ",→;"])
        #expect(hunks("docs, see", "documentation see") == ["docs→documentation", ",→"])
        #expect(hunks("a ,b c", "a x c") == [",→", "b→x"])
        #expect(hunks("same", "same").isEmpty)
        #expect(hunks("one two", "one two three") == ["→ three"])
        let long = (0...WordDiff.tokenLimit).map { "w\($0)" }.joined(separator: " ")
        #expect(hunks("start " + long + " end", "begin " + long + " finish").count == 1)
    }

    /// A line break put inside a code span cuts it in two around the break, as the view does where one is typed there (a
    /// code span can't hold one); inside raw HTML's source, it's refused.
    @Test
    func aBreakPutInsideCodeCutsIt() {
        var code = MarkdownParser.parse(SourceBuffer("Run `make all` now.\n"))
        let place = DocumentPosition(index: 0, offset: 8)
        #expect(code.replaceText(from: place, to: place, with: "\u{2028}") != nil)
        #expect(written(code) == "Run `make`\\\n` all` now.\n")
        #expect(readsBack(code))
        // Several at once, one at a code span's start, one inside it.
        var several = MarkdownParser.parse(SourceBuffer("Run `make all now` please.\n"))
        let span = DocumentPosition(index: 0, offset: 4)
        #expect(several.replaceText(from: span, to: DocumentPosition(index: 0, offset: 8), with: "\u{2028}make\u{2028}") != nil)
        #expect(readsBack(several))
        var raw = MarkdownParser.parse(SourceBuffer("Run <span title=\"a b\">x</span> now.\n"))
        let inTag = DocumentPosition(index: 0, offset: 12)
        #expect(raw.replaceText(from: inTag, to: inTag, with: "\u{2028}") == nil)
        #expect(written(raw) == "Run <span title=\"a b\">x</span> now.\n")
    }
}
