import Foundation
import Testing

@testable import MarkneatKit

extension SourceCommandsTests {
    @Test(arguments: [
        ("Ti‸tle", BlockStyle.heading(2), "## Ti‸tle"),
        ("# Ti‸tle", .heading(3), "### Ti‸tle"),
        ("‸", .heading(1), "# ‸"),
        ("- it‸em", .heading(2), "- ## it‸em"),
        ("> ⟨one\n> two⟩", .heading(1), "> # ⟨one\n> # two⟩"),
        ("⟨one\n\ntwo⟩", .heading(1), "# ⟨one\n\n# two⟩"),
        ("## Ti‸tle ##", .paragraph, "Ti‸tle"),
        ("```\nco‸de\n```\n", .paragraph, "co‸de\n"),
        ("li‸ne", .codeBlock, "```\nli‸ne\n```"),
        ("⟨a\nb⟩\nc", .codeBlock, "```\n⟨a\nb⟩\n```\nc"),
        ("⟨```\nx\n```⟩", .codeBlock, "⟨x⟩"),
        ("‸\n", .codeBlock, "```\n‸\n```\n"),
        ("- it‸em", .codeBlock, "- ```\n  it‸em\n  ```"),
        ("- ```\n  it‸em\n  ```", .codeBlock, "- it‸em"),
        ("hello‸\nnext", .codeBlock, "```\nhello‸\n```\nnext"),
        ("- > ‸q", .codeBlock, "- > ```\n  > ‸q\n  > ```"),
        ("1. a\n2.‸", .codeBlock, "1. a\n2. ```\n   ‸\n   ```"),
        ("- Run this:\n\n  npm ‸install\n", .codeBlock, "- Run this:\n\n  ```\n  npm ‸install\n  ```\n"),
        ("- ⟨a\n- b⟩", .codeBlock, "```\n- ⟨a\n- b⟩\n```"),
        ("- ⟨item\n\nafter⟩", .codeBlock, "```\n- ⟨item\n\nafter⟩\n```"),
        ("text\n\n    ⟨code line⟩", .codeBlock, "text\n\n```\n    ⟨code line⟩\n```"),
        ("- a\n\n  ‸", .codeBlock, "- a\n\n  ```\n  ‸\n  ```"),
        ("-   item\n\n    mo‸re", .codeBlock, "-   item\n\n    ```\n    mo‸re\n    ```"),
        ("> ‸", .codeBlock, "> ```\n> ‸\n> ```"),
        ("⟨run ```x\n````y⟩", .codeBlock, "`````\n⟨run ```x\n````y⟩\n`````"),
        ("⟨one\ntwo⟩", .bulletedList, "- ⟨one\n- two⟩"),
        ("- ⟨one\n- two⟩", .bulletedList, "⟨one\n\ntwo⟩"),
        ("1. a‸\n2. b", .numberedList, "a‸\n\n2. b"),
        ("⟨1. a\n2. b\n3. c⟩", .numberedList, "⟨a\n\nb\n\nc⟩"),
        ("1. First‸ item\n   wraps here\n2. Second", .numberedList, "First‸ item\nwraps here\n\n2. Second"),
        ("⟨one\n- two⟩", .bulletedList, "- ⟨one\n- two⟩"),
        ("⟨one\ntwo⟩", .numberedList, "1. ⟨one\n2. two⟩"),
        ("1. a\n2. b\n‸c", .numberedList, "1. a\n2. b\n3. ‸c"),
        ("* [ ] a\n\n‸b", .taskList, "* [ ] a\n\n* [ ] ‸b"),
        ("1) [ ] a\n‸b", .taskList, "1) [ ] a\n2) [ ] ‸b"),
        ("1. a\n\nPara\n\n‸b", .numberedList, "1. a\n\nPara\n\n1. ‸b"),
        ("1. a\n\nPara\n\n‸b", .taskList, "1. a\n\nPara\n\n- [ ] ‸b"),
        ("- ⟨one\n* two⟩", .numberedList, "1. ⟨one\n2. two⟩"),
        ("⟨one\ntwo⟩", .taskList, "- [ ] ⟨one\n- [ ] two⟩"),
        ("1. o‸ne", .taskList, "1. [ ] o‸ne"),
        ("- [x] o‸ne", .bulletedList, "- o‸ne"),
        ("- [ ] o‸ne", .taskList, "o‸ne"),
        ("  - ne‸sted", .bulletedList, "  ne‸sted"),
        ("⟨one\n\ntwo⟩", .quote, "> ⟨one\n>\n> two⟩"),
        ("> ⟨one\n>\n> two⟩", .quote, "⟨one\n\ntwo⟩"),
        ("```\nco‸de\n```", .quote, "> ```\n> co‸de\n> ```"),
        ("‸", .quote, "> ‸")
    ])
    func appliesBlockStyles(marked: String, style: BlockStyle, expected: String) {
        #expect(Self.run(marked, Self.apply(style)) == expected)
    }

    @Test
    func stylesThatChangeNothingRefuse() {
        #expect(Self.run("# Ti‸tle", Self.apply(.heading(1))) == nil)
        #expect(Self.run("Pl‸ain", Self.apply(.paragraph)) == nil)
        #expect(Self.run("---\nti‸tle: x\n---", Self.apply(.codeBlock)) == nil)
        #expect(Self.run("| a‸ | b |", Self.apply(.heading(1))) == nil)
        #expect(Self.run("| a | b |\n| - | - |\n| 1‸ | 2 |", Self.apply(.quote)) == nil)
        #expect(Self.run("| a | b |\n| - | - |\n⟨| 1 | 2 |\n| 3 | 4 |⟩", Self.apply(.quote)) == nil)
        #expect(Self.run("⟨Intro\n| a⟩ | b |\n| - | - |", Self.apply(.quote)) == nil)
        #expect(Self.run("Int‸ro\n| a | b |\n| - | - |", Self.apply(.quote)) == nil)
        #expect(Self.run("## Res‸ults\n| a | b |\n| - | - |", Self.apply(.quote)) == "> ## Res‸ults\n| a | b |\n| - | - |")
        for style in [BlockStyle.bulletedList, .numberedList, .taskList] {
            #expect(Self.run("Int‸ro\n| a | b |\n| - | - |", Self.apply(style)) == nil)
            #expect(Self.run("⟨One\nIntro⟩\n| a | b |\n| - | - |", Self.apply(style)) == nil)
            #expect(!Self.can("Int‸ro\n| a | b |\n| - | - |", { SourceCommands.canApply(style, in: $0, selection: $1, states: $2) }))
        }
        #expect(Self.run("> Int‸ro\n> | a | b |\n> | - | - |", Self.apply(.bulletedList)) == nil)
        #expect(Self.run("Pa‸ra\nwrap\n| a | b |\n| - | - |", Self.apply(.bulletedList)) == nil)
        #expect(Self.run("Pa‸ra\nwrap\n| a | b |\n| - | - |", Self.apply(.quote)) == nil)
        // Menus read one line down, so these say yes and the commands beep.
        for style in [BlockStyle.bulletedList, .quote] {
            #expect(Self.can("Pa‸ra\nwrap\n| a | b |\n| - | - |", { SourceCommands.canApply(style, in: $0, selection: $1, states: $2) }))
        }
        #expect(Self.run("⟨Intro\n| a | b |\n| - | - |\n\nAfter⟩", Self.apply(.bulletedList)) == nil)
        #expect(Self.run("⟨One\nTwo⟩\n| a | b |\n| - | - |", Self.apply(.numberedList)) == nil)
        #expect(Self.run("⟨One\nTwo⟩\n\n| a | b |\n| - | - |", Self.apply(.numberedList)) == "1. ⟨One\n2. Two⟩\n\n| a | b |\n| - | - |")
        #expect(Self.run("1. Int‸ro\n| a | b |\n| - | - |", Self.apply(.bulletedList)) == "- Int‸ro\n| a | b |\n| - | - |")
        #expect(Self.run("Int‸ro\n\n| a | b |\n| - | - |", Self.apply(.bulletedList)) == "- Int‸ro\n\n| a | b |\n| - | - |")
        #expect(Self.run("⟨| a | b |\n| - | - |⟩", Self.apply(.quote)) == "> ⟨| a | b |\n> | - | - |⟩")
        #expect(Self.run("- [ ] Ca‸ll", Self.apply(.heading(2))) == nil)
        #expect(Self.run("| a | b |\n| - | - |\n| ⟨1 | 2⟩ |", { SourceCommands.insert(.link, in: $0, selection: $1, states: $2) }) == nil)
    }

    @Test
    func noTaskItemGoesInAQuote() {
        #expect(Self.run("> it‸em", Self.apply(.taskList)) == nil)
        #expect(Self.run("- [ ] it‸em", Self.apply(.quote)) == nil)
        #expect(!Self.can("> it‸em", { SourceCommands.canApply(.taskList, in: $0, selection: $1, states: $2) }))
        #expect(!Self.can("- [ ] it‸em", { SourceCommands.canApply(.quote, in: $0, selection: $1, states: $2) }))
    }

    @Test
    func menusAskTheFirstLineOnly() {
        func can(_ style: BlockStyle, _ marked: String) -> Bool {
            Self.can(marked, { SourceCommands.canApply(style, in: $0, selection: $1, states: $2) })
        }
        #expect(!can(.heading(1), "# Ti‸tle"))
        #expect(can(.heading(2), "# Ti‸tle"))
        #expect(!can(.paragraph, "Pl‸ain"))
        #expect(can(.paragraph, "```\nco‸de\n```"))
        #expect(can(.bulletedList, "- it‸em"))
        #expect(!can(.bulletedList, "---\nti‸tle: x\n---"))
    }

    @Test(arguments: [
        ("- a\n- b‸", false, "- a\n  - b‸"),
        ("- a\nlazy\n- b‸", false, "- a\nlazy\n  - b‸"),
        ("- a\nlazy\n\n- b‸", false, "- a\nlazy\n\n  - b‸"),
        ("- a\n\n```\ncode\n```\n\n- b‸", false, nil),
        ("- a\n---\n- b‸", false, nil),
        ("- a\n- b\n\nNext:\n- c‸\n- d", false, nil),
        ("1. a\n2. ```sh\n   x\n   ```\n3. b‸", false, "1. a\n2. ```sh\n   x\n   ```\n   1. b‸"),
        ("- z\n- a‸\n  ```\n  x\n- b\n- c", false, "- z\n  - a‸\n    ```\n    x\n- b\n- c"),
        ("- x\n\nText\n\n- a‸", false, nil),
        ("- x\n\n# H\n\n⟨- a\n- b⟩", false, "- x\n\n# H\n\n⟨- a\n  - b⟩"),
        ("1. a\n2. b‸", false, "1. a\n   1. b‸"),
        ("1. a\n   1. x\n2. b‸", false, "1. a\n   1. x\n   2. b‸"),
        ("1. a\n   - x\n2. b‸", false, "1. a\n   - x\n   - b‸"),
        ("1. a\n    - x\n2. b‸", false, "1. a\n    - x\n    - b‸"),
        ("- a\n    1. x\n- b‸", false, "- a\n    1. x\n    2. b‸"),
        ("- a\n    1. x\n       - y\n- b‸", false, "- a\n    1. x\n       - y\n    2. b‸"),
        ("⟨1. a\n    - x\n2. b\n3. c⟩", false, "⟨1. a\n    - x\n    - b\n    - c⟩"),
        ("1. - x\n2. b‸", false, "1. - x\n   - b‸"),
        ("- a\n  1. x\n\n  more\n- b‸", false, "- a\n  1. x\n\n  more\n  - b‸"),
        ("- a\n    1. x\n\n  more\n- b‸", false, "- a\n    1. x\n\n  more\n  - b‸"),
        ("- a\n  1. x\n  more\n- b‸", false, "- a\n  1. x\n  more\n  2. b‸"),
        ("- a\n  1. x\n\n  ```\n  code\n  ```\n- b‸", false, "- a\n  1. x\n\n  ```\n  code\n  ```\n  - b‸"),
        ("- a\n  1. x\n  > q\n- b‸", false, "- a\n  1. x\n  > q\n  - b‸"),
        ("- a\n  1. x\n  ***\n- b‸", false, "- a\n  1. x\n  ***\n  - b‸"),
        ("1. a\n   1. x\n\n   more\n2. b‸", false, "1. a\n   1. x\n\n   more\n   1. b‸"),
        ("- a\n      - x\n- b‸", false, "- a\n      - x\n  - b‸"),
        ("⟨1. a\n2. b\n3. c⟩", false, "⟨1. a\n   1. b\n   2. c⟩"),
        ("1. a\n‸2. b", false, "1. a\n   ‸1. b"),
        ("⟨1. a\n2. b\n   - x\n3. c⟩", false, "⟨1. a\n   1. b\n      - x\n   2. c⟩"),
        ("1. a\n⟨2. b\n\n- c\n- d⟩", false, "1. a\n   ⟨1. b\n\n- c\n  - d⟩"),
        ("1. a\n   - b‸\n     more\n2. c", true, "1. a\n2. b‸\n   more\n2. c"),
        ("- a\n  1. b‸\n  2. c", true, "- a\n- b‸\n  1. c"),
        ("9. a\n   - b‸\n   - c", true, "9. a\n10. b‸\n    - c"),
        ("- a\n- b‸", true, "- a\n\nb‸"),
        ("⟨1. a\n2. b⟩", true, "⟨a\n\nb⟩"),
        ("1. a\n2. b‸\n   1. x\n   2. y\n3. c", true, "1. a\n\nb‸\n1. x\n2. y\n3. c"),
        ("* a\n* b‸\n  > q\n* c", false, "* a\n  * b‸\n    > q\n* c"),
        ("- a\n  > q\n- b‸", false, "- a\n  > q\n  - b‸"),
        ("- x\n- a‸\n  > ```\n  > code\n  > ```\n- b", false, "- x\n  - a‸\n    > ```\n    > code\n    > ```\n- b"),
        ("- x\n- a‸\n  > q\n  >\n  > r\n- b", false, "- x\n  - a‸\n    > q\n    >\n    > r\n- b"),
        ("- a\n- b‸\n  more\n- c", false, "- a\n  - b‸\n    more\n- c"),
        ("- b‸", false, nil),
        ("- a\n  - b‸", true, "- a\n- b‸"),
        ("- b‸\n  more", true, "b‸\nmore"),
        ("> - a\n> - b‸", false, "> - a\n>   - b‸"),
        ("- ⟨a\n  - b⟩", true, "⟨a\n- b⟩"),
        ("- a\n- b‸\n  ```\n  > x\n  ```", false, "- a\n  - b‸\n    ```\n    > x\n    ```"),
        ("1. > ‸a\n   > more", true, "> ‸a\n> more"),
        ("> foo\n- > - ‸a", true, "> foo\n\n> - ‸a"),
        ("- Fruits\n  1. apple‸\n    - red\n  2. pear", true, "- Fruits\n- apple‸\n    - red\n  1. pear"),
        ("⟨1. Install\n  - brew\n  - apt\n2. Run⟩", true, "⟨Install\n\n  brew\n\n  apt\n\nRun⟩"),
        ("1. a\n  - b‸\n2. c", true, "1. a\n\n  b‸\n\n2. c"),
        ("- Setup\n  1. Install\n    - brew‸\n    - apt\n  2. Run", true, "- Setup\n  1. Install\n- brew‸\n  - apt\n  2. Run"),
        ("1. Install\n  - brew\n  - apt\n2. Run‸", false, nil)
    ])
    func shiftsListItems(marked: String, outward: Bool, expected: String?) {
        #expect(Self.run(marked, Self.shift(outward: outward)) == expected)
    }

    @Test
    func indentStopsAtTheDeepestContainer() {
        var lines: [String] = []
        for depth in 0..<ContainerPath.maximumDepth {
            lines.append(String(repeating: "  ", count: depth) + "- item")
        }
        let marked = lines.joined(separator: "\n") + "\n" + String(repeating: "  ", count: ContainerPath.maximumDepth - 1) + "- ‸last"
        #expect(Self.run(marked, Self.shift(outward: false)) == nil)
        // One level less reaches the deepest container, as the rendered view's Tab does.
        let shallower = lines.dropLast().joined(separator: "\n") + "\n" + String(repeating: "  ", count: ContainerPath.maximumDepth - 2) + "- ‸last"
        #expect(Self.run(shallower, Self.shift(outward: false)) != nil)
    }

    /// The lines under an item stay in it as a wider marker moves its text, or as a quote goes around it.
    @Test(arguments: [
        ("- Ap‸ples\n  - Green\n- Pears", BlockStyle.numberedList, "1. Ap‸ples\n   - Green\n- Pears"),
        ("- Ap‸ples\n\n  More.\n- Pears", .numberedList, "1. Ap‸ples\n\n   More.\n- Pears"),
        ("⟨1. Apples\n   - Green⟩", .bulletedList, "⟨- Apples\n  - Green⟩"),
        ("- Apples\n  - Gr‸een\n- Pears", .quote, "- Apples\n  > - Gr‸een\n- Pears"),
        ("- Ap‸ples\n  - Green\n\n  More.\n- Pears", .quote, "> - Ap‸ples\n>   - Green\n>\n>   More.\n- Pears"),
        ("> - Ap‸ples\n>   - Green\n- Pears", .quote, "- Ap‸ples\n  - Green\n- Pears"),
        ("- a‸\n  ```\n  x\n\n  y\n  ```\n- b", .numberedList, "1. a‸\n   ```\n   x\n\n   y\n   ```\n- b"),
        ("⟨- a\n  - x\n- b\n  - y⟩", .numberedList, "⟨1. a\n   1. x\n2. b\n   1. y⟩"),
        ("- a\n  - b\n\n    mo‸re\n- c", .quote, "- a\n  - b\n\n    > mo‸re\n- c"),
        ("- a\nwrap\n\n  mo‸re\n- b", .quote, "- a\nwrap\n\n  > mo‸re\n- b"),
        ("10. ten\n11. el‸even\n    - sub\n12. twelve", .numberedList, "10. ten\n\nel‸even\n- sub\n12. twelve"),
        ("9. z\n⟨10. a\n    > 1. b⟩", .numberedList, "9. z\n\n⟨a\n>\n> b⟩"),
        ("⟨1. a\n   1. b⟩\n\n      more\n2. c", .numberedList, "⟨a\n\nb⟩\n\nmore\n\n2. c"),
        ("⟨1. a\n   1. b⟩\n2. c", .numberedList, "⟨a\n\nb⟩\n\n2. c"),
        ("* one\n* tw‸o\n    * deep\n* three", .bulletedList, "* one\n\ntw‸o\n  * deep\n* three"),
        ("⟨a\nb\n\n```\nx\n```\n\nc⟩", .numberedList, "1. ⟨a\n2. b\n\n```\nx\n```\n\n1. c⟩"),
        ("⟨> - a\n\nx\n\n> - b⟩", .numberedList, "⟨> 1. a\n\n1. x\n\n> 1. b⟩"),
        ("- a\n  - b\n\n  para\n\n    mo‸re\n- c", .quote, "- a\n  - b\n\n  para\n\n  >   mo‸re\n- c"),
        ("- a\n\n\tmo‸re\n- b", .quote, "- a\n\n\t> mo‸re\n- b"),
        ("- a\n\ntext\n\n  mo‸re", .quote, "- a\n\ntext\n\n>   mo‸re"),
        ("- a\n\n  ```‸\n  x\n  ```\n- b", .quote, "- a\n\n  > ```‸\n  > x\n  > ```\n- b"),
        ("- a\n  - b\n⟨\n  - c⟩", .quote, "- a\n  - b\n  >⟨\n  > - c⟩"),
        ("- a‸\n  > q1\n  >\n  > q2\n- b", .numberedList, "1. a‸\n   > q1\n   >\n   > q2\n- b"),
        ("- a‸\n  ```\n  x\n- b\n- c", .quote, "> - a‸\n>   ```\n>   x\n- b\n- c"),
        ("1. a\n2. Lock up\n‸\n   More.\n3. Leave", .quote, "1. a\n2. Lock up\n   > ‸\n   More.\n3. Leave"),
        ("⟨1. a\n\n> q\n\nb⟩", .numberedList, "⟨1. a\n\n> 1. q\n\n1. b⟩"),
        ("1. a\n2. Run:\n   ```sh\n   x\n   ```\n\nNext‸", .numberedList, "1. a\n2. Run:\n   ```sh\n   x\n   ```\n\n3. Next‸"),
        ("1. a\n2. Run:\n   ```sh\n   x\n   ```\n\nNext‸", .taskList, "1. a\n2. Run:\n   ```sh\n   x\n   ```\n\n3. [ ] Next‸"),
        ("1. a\n\n```\nx\n```\n\nNext‸", .numberedList, "1. a\n\n```\nx\n```\n\n1. Next‸"),
        ("- a\n‸", .quote, "- a\n> ‸"),
        ("1. a\n2. b\n\n‸\n\nThen.", .quote, "1. a\n2. b\n\n> ‸\n\nThen."),
        ("1. a\n‸\n2. b", .quote, "1. a\n   > ‸\n2. b"),
        ("1. a\n   ```\n   x\n   ```\n‸\n   More.\n2. b", .quote, "1. a\n   ```\n   x\n   ```\n   > ‸\n   More.\n2. b"),
        ("1. a\n   > q\n‸\n   More.\n2. b", .quote, "1. a\n   > q\n   > ‸\n   More.\n2. b"),
        ("1. a\n   > q\n\nb‸", .numberedList, "1. a\n   > q\n\n2. b‸"),
        ("1. a\n2. Run:\n   > ```\n   > x\n   > ```\n\nNext‸", .numberedList, "1. a\n2. Run:\n   > ```\n   > x\n   > ```\n\n3. Next‸"),
        ("> 1. x\n\nb‸", .numberedList, "> 1. x\n\n1. b‸"),
        ("1. a\n\n> b‸", .numberedList, "1. a\n\n> 1. b‸"),
        ("> 1. a\n>\n> b‸", .numberedList, "> 1. a\n>\n> 2. b‸"),
        ("⟨> 1. a\n>\n> b⟩", .numberedList, "⟨> 1. a\n>\n> 2. b⟩"),
        ("⟨1. a\n\n> ```\n> x\n> ```\n\nb⟩", .numberedList, "⟨1. a\n\n> ```\n> x\n> ```\n\n1. b⟩"),
        ("- a\n‸\n  - b", .quote, "- a\n  > ‸\n  - b"),
        ("1. a\n   > q\n‸\n2. b", .quote, "1. a\n   > q\n   > ‸\n2. b"),
        ("- a long\nwrapped line\n‸\n- b", .quote, "- a long\nwrapped line\n  > ‸\n- b"),
        ("text\n‸\n- b", .quote, "text\n> ‸\n- b"),
        ("1. > - a\n   > - b\n‸\n2. c", .quote, "1. > - a\n   > - b\n   > ‸\n2. c"),
        ("- > a\n\n  More‸\n- b", .quote, "- > a\n\n  > More‸\n- b"),
        ("1. > Note: x\n‸\n   More.\n2. c", .quote, "1. > Note: x\n   > ‸\n   More.\n2. c"),
        ("1. > ‸a", .bulletedList, "- > ‸a"),
        ("1. > ‸a", .numberedList, "> ‸a"),
        ("- > a‸\n  > more", .numberedList, "1. > a‸\n   > more"),
        ("10. > ‸a\n    > more", .numberedList, "> ‸a\n> more"),
        ("1) a\n‸b", .numberedList, "1) a\n2) ‸b"),
        ("⟨1) a\n2) b\nc⟩", .numberedList, "⟨1) a\n2) b\n3) c⟩"),
        ("* a\n‸b", .bulletedList, "* a\n* ‸b"),
        ("⟨* a\nb⟩", .taskList, "⟨* [ ] a\n* [ ] b⟩"),
        ("⟨1. a\n2. b\nc⟩", .taskList, "⟨1. [ ] a\n2. [ ] b\n3. [ ] c⟩"),
        ("1. a\n‸b", .bulletedList, "1. a\n- ‸b"),
        ("- a\n- > b‸", .bulletedList, "- a\n\n> b‸"),
        ("9. text\n10. > a‸", .numberedList, "9. text\n\n> a‸"),
        ("- > a‸\n  > b\n2. c", .bulletedList, "> a‸\n> b\n\n2. c"),
        ("1. > Note: steps\n   > ‸Open it", .numberedList, "1. > Note: steps\n   > 1. ‸Open it"),
        ("1. > 1) a\n   > ‸b", .numberedList, "1. > 1) a\n   > 2) ‸b"),
        ("* > - a\n  > ‸b", .bulletedList, "* > - a\n  > - ‸b"),
        ("- > 1. a\n  > b‸", .numberedList, "- > 1. a\n  > 2. b‸"),
        ("- a\n- > - b‸", .bulletedList, "- a\n- > b‸"),
        ("- Fruits\n  1. apple‸\n    - red\n  2. pear", .numberedList, "- Fruits\n\n  apple‸\n    - red\n  2. pear"),
        ("1. ‸a\n   1. x\n2. b", .numberedList, "‸a\n1. x\n2. b"),
        ("1. a\n2. > 1. b‸", .numberedList, "1. a\n2. > b‸"),
        ("- 1. a‸\n  2. b", .numberedList, "- a‸\n\n  2. b"),
        ("- > Quote\n\n  ⟨Note⟩", .codeBlock, "- > Quote\n\n  ```\n  ⟨Note⟩\n  ```"),
        ("⟨> 1. a\n\n> b⟩", .numberedList, "⟨> 1. a\n\n> 1. b⟩"),
        ("⟨> > 1. a\n>\n> > b⟩", .numberedList, "⟨> > 1. a\n>\n> > 1. b⟩"),
        ("⟨- First\n\n  More.\n\n- Second⟩", .numberedList, "⟨1. First\n\n   More.\n\n2. Second⟩"),
        ("⟨- a\n  - x\n\n  More.\n- b⟩", .numberedList, "⟨1. a\n   1. x\n\n   More.\n2. b⟩"),
        ("⟨- a\n  - x\n\n  More.\n\n  - y\n- b⟩", .numberedList, "⟨1. a\n   1. x\n\n   More.\n\n   1. y\n2. b⟩"),
        ("⟨- a\n  - x\n  wrapped\n  - y\n- b⟩", .numberedList, "⟨1. a\n   1. x\n   wrapped\n   2. y\n2. b⟩"),
        ("⟨- First\n\n  More.\n\n- Second⟩", .bulletedList, "⟨First\n\nMore.\n\nSecond⟩")
    ])
    func itemsKeepTheLinesUnderThem(marked: String, style: BlockStyle, expected: String) {
        #expect(Self.run(marked, Self.apply(style)) == expected)
    }
}
