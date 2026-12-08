import Testing

@testable import MarkneatKit

extension FrontMatterFieldsTests {
    private func edited(_ yaml: String, _ edit: (FrontMatterFields) -> FrontMatterEdit) throws -> String? {
        let fields = try #require(FrontMatterFields(reading: "---\n\(yaml)\n---"))
        return fields.applying(edit(fields))
    }

    private func id(_ key: String, _: FrontMatterFields) -> FrontMatterFields.FieldID {
        FrontMatterFields.FieldID(key: key, occurrence: 0)
    }

    @Test(arguments: [
        ("title: Old  # keep\n# note\nx: 1", "New", "title: New  # keep\n# note\nx: 1"),
        ("title: 'Old'", "It's", "title: 'It''s'"),
        ("title: \"Old\"", "New", "title: \"New\""),
        ("title:", "New", "title: New"),
        ("title:   # later", "New", "title:   New # later"),
        ("title: Old", "", "title:"),
        ("title: Old", "a: b", "title: \"a: b\""),
        ("title: Old", "true", "title: true"),
        ("title: Old\n\n  # later\nx: 1", "New", "title: New\n\n  # later\nx: 1"),
        ("title: Old", "a\u{2028}b", "title: \"a\\Lb\"")
    ])
    func setValueRewritesOnlyTheValue(yaml: String, value: String, expected: String) throws {
        #expect(try edited(yaml) { .setValue(id("title", $0), value: value) } == "---\n\(expected)\n---")
    }

    @Test(arguments: [
        ("title: Old  # keep\nx: 1", "a\n\n  b", "title: |  # keep\n  a\n\n    b\nx: 1"),
        ("title:", "a\nb", "title: |\n  a\n  b"),
        ("title: 'Old'", "a\nb", "title: |\n  a\n  b"),
        ("title: \"Old\"", "a\nb", "title: \"a\\nb\""),
        ("title: |- # c\n    old\n\n    lines\nx: 1", "new\n \nlines", "title: |- # c\n    new\n     \n    lines\nx: 1"),
        ("title: |\n  old\n  lines", "one", "title: |\n  one"),
        ("title: |\n  old\n  lines\nx: 1", "", "title:\nx: 1"),
        ("title: | # c\n  old", "", "title:  # c"),
        ("title: |\n  old", " lead\nx", "title: \" lead\\nx\""),
        ("title: |\n  old", "a\n  ", "title: \"a\\n  \""),
        ("title: Old", "\nb", "title: |\n\n  b"),
        ("title: |", "x\ny", "title: |\n  x\n  y"),
        ("title: Old\n  # later", "a\nb", "title: \"a\\nb\"\n  # later"),
        ("title: Old\n    \n \t\nx: 1", "a\nb", "title: |\n  a\n  b\n\n\nx: 1"),
        ("title: |\n  old\n     \nx: 1", "new", "title: |\n  new\n\nx: 1"),
        ("title: |\n  old\n\n  \t\nx: 1", "", "title:\n\n\nx: 1"),
        ("title: Old", "a\nb\u{2029}", "title: \"a\\nb\\P\""),
        ("title: Old", "a\u{7}\nb", "title: \"a\\u0007\\nb\"")
    ])
    func multiLineFieldsAreWrittenInKind(yaml: String, value: String, expected: String) throws {
        let written = try #require(try edited(yaml) { .setValue(id("title", $0), value: value) })
        #expect(written == "---\n\(expected)\n---")
        #expect(FrontMatterFields(reading: written)?.fields.first?.value == .text(value))
    }

    @Test
    func editsThatChangeNothingOrNoLongerApplyReturnNil() throws {
        #expect(try edited("title: Same") { .setValue(id("title", $0), value: "Same") } == nil)
        #expect(try edited("title: x") { _ in .setValue(FrontMatterFields.FieldID(key: "other", occurrence: 0), value: "y") } == nil)
        #expect(try edited("about: |\n  x") { .setValue(id("about", $0), value: "x") } == nil)
        #expect(try edited("about: >\n  x") { .setValue(id("about", $0), value: "y") } == nil)
        #expect(try edited("title: x") { _ in .addField(name: "title", value: "y") } == nil)
        #expect(try edited("title: x") { _ in .addField(name: "  ", value: "y") } == nil)
        #expect(try edited("tags: [a]") { _ in .addTag("A") } == nil)
        #expect(try edited("tags: [a]") { _ in .removeTag("b") } == nil)
        #expect(try edited("tags: {a: b}") { _ in .addTag("c") } == nil)
        #expect(try edited("tags: [a]") { _ in .addField(name: "tags", value: "b") } == nil)
        #expect(try edited("title: x") { _ in .addField(name: "tags", value: " , ") } == nil)
        #expect(try edited("title: x") { _ in .addTag("a\nb") } == nil)
        let full = (0..<FrontMatterFields.fieldLimit).map { "f\($0): x" }.joined(separator: "\n")
        #expect(try edited(full) { _ in .addField(name: "more", value: "") } == nil)
        #expect(try edited(full) { _ in .addTag("a") } == nil)
        #expect(try edited("title: x") { _ in .addField(name: "a\nb", value: "y") } == nil)
    }

    @Test(arguments: [
        ("title: x\n# end", "date", "2026-12-07", "title: x\ndate: 2026-12-07\n# end"),
        ("# only a comment", "date", "", "# only a comment\ndate:"),
        ("title: x", "my key: odd", "v", "title: x\n\"my key: odd\": v"),
        ("title: x", "tags", "a, b", "title: x\ntags: [a, b]"),
        ("title: x", "tags", "a\nb", "title: x\ntags: [a, b]"),
        ("title: x", "about", "a\n\nb", "title: x\nabout: |\n  a\n\n  b"),
        ("title: x\n    ", "about", "a\nb", "title: x\nabout: |\n  a\n  b\n"),
        ("title: x\n  \t", "date", "", "title: x\ndate:\n")
    ])
    func addFieldGoesAfterTheLastField(yaml: String, name: String, value: String, expected: String) throws {
        #expect(try edited(yaml) { _ in .addField(name: name, value: value) } == "---\n\(expected)\n---")
    }

    @Test
    func removeFieldTakesItsLines() throws {
        #expect(try edited("a: 1\nabout: |\n  x\n  y\nb: 2") { .removeField(id("about", $0)) } == "---\na: 1\nb: 2\n---")
        #expect(try edited("\na: 1\nb: 2") { .removeField(id("a", $0)) } == "---\nb: 2\n---")
        #expect(try edited("a: 1\n\n") { .removeField(id("a", $0)) } == "---\n---")
        #expect(try edited("a: 1\n# kept") { .removeField(id("a", $0)) } == "---\n# kept\n---")
        #expect(try edited("a:\nb: 2\n  \t\nc: 3") { .removeField(id("b", $0)) } == "---\na:\n\nc: 3\n---")
    }

    @Test(arguments: [
        ("tags: [a, b]  # c", "x", "tags: [a, b, x]  # c"),
        ("tags: [ a,b ]", "x", "tags: [ a,b,x ]"),
        ("tags: []", "x", "tags: [x]"),
        ("tags:", "x", "tags: [x]"),
        ("tags: a, b", "x", "tags: a, b, x"),
        ("tags: travel", "japan", "tags: [travel, japan]"),
        ("tags: travel japan", "x", "tags: [travel, japan, x]"),
        ("tags: null", "x", "tags: [x]"),
        ("tags:\n  -", "x", "tags:\n  -\n  - x"),
        ("tags:\n-\n- a", "x", "tags:\n-\n- a\n- x"),
        ("tags: [a]", "null", "tags: [a, \"null\"]"),
        ("tags: [a]  # c", "#b #c", "tags: [a, \"#b #c\"]  # c"),
        ("tags: 'a, b'", "x", "tags: 'a, b, x'"),
        ("tags: a, b", "x, y", "tags: [a, b, \"x, y\"]"),
        ("tags:\n  - a\n  - b\nnext: 1", "x", "tags:\n  - a\n  - b\n  - x\nnext: 1"),
        ("title: t", "x", "title: t\ntags: [x]"),
        ("title: t", "a b", "title: t\ntags: [a b]"),
        ("title: t", "#x", "title: t\ntags: [\"#x\"]")
    ])
    func addTagKeepsTheListsStyle(yaml: String, tag: String, expected: String) throws {
        let written = try #require(try edited(yaml) { _ in .addTag(tag) })
        #expect(written == "---\n\(expected)\n---")
        #expect(FrontMatterFields(reading: written)?.tags.contains(tag) == true)
    }

    @Test(arguments: [
        ("tags: [a, \"B\", c]", "b", "tags: [a, c]"),
        ("tags: [a, A, b]", "a", "tags: [b]"),
        ("tags: a, b, c", "b", "tags: a, c"),
        ("tags: a b c", "b", "tags: a c"),
        ("tags: machine learning, swift", "swift", "tags: [machine learning]"),
        ("tags: [a, *ref, b]", "b", "tags: [a, *ref]"),
        ("tags:\n  - a\t# c\n  - b", "b", "tags:\n  - a\t# c"),
        ("tags:\n  - a\n  # note\n  - b", "a", "tags:\n  # note\n  - b"),
        ("title: t\ntags: [a]\nx: 1", "a", "title: t\nx: 1"),
        ("tags:\n  - a\nx: 1", "a", "x: 1")
    ])
    func removeTagKeepsTheListsStyle(yaml: String, tag: String, expected: String) throws {
        #expect(try edited(yaml) { _ in .removeTag(tag) } == "---\n\(expected)\n---")
    }

    @Test
    func aFieldsIDOutlivesLinesAddedAboveIt() throws {
        let fields = try #require(FrontMatterFields(reading: "---\ntags:\n  - a\ntitle: Old\n---"))
        let title = try #require(fields.fields.last).id
        let added = try #require(fields.applying(.addTag("b")))
        let reread = try #require(FrontMatterFields(reading: added))
        #expect(reread.applying(.setValue(title, value: "New")) == "---\ntags:\n  - a\n  - b\ntitle: New\n---")
    }

    @Test
    func creatingWritesOnlyForAddedTagsAndFields() {
        #expect(FrontMatterFields.creating(.addTag("travel")) == "---\ntags: [travel]\n---")
        #expect(FrontMatterFields.creating(.addField(name: "date", value: "")) == "---\ndate:\n---")
        #expect(FrontMatterFields.creating(.removeTag("x")) == nil)
        #expect(FrontMatterFields.creating(.addTag(" ")) == nil)
    }
}
