import Testing

@testable import MarkneatKit

struct FrontMatterFieldsTests {
    @Test(arguments: [
        ("title: Kyoto", FrontMatterFields.Value.text("Kyoto")),
        ("title: Kyoto  # where", .text("Kyoto")),
        ("title: a#b", .text("a#b")),
        ("title:", .text("")),
        ("title:   # none yet", .text("")),
        ("title: 'It''s'", .text("It's")),
        ("title: \"Tab\\there \\u00e9\"", .text("Tab\there é")),
        ("title: \"q\" # c", .text("q")),
        ("title: -5", .text("-5")),
        ("title: >-", .fixed(">-")),
        ("title: &a x", .fixed("&a x")),
        ("title: *a", .fixed("*a")),
        ("title: {a: b}", .fixed("{a: b}")),
        ("title: [a, b]", .fixed("[a, b]")),
        ("title: a: b", .fixed("a: b")),
        ("title: \"unclosed", .fixed("\"unclosed")),
        ("title: \"a\\nb\"", .text("a\nb")),
        ("title: ~", .text("")),
        ("title: null # unset", .text("")),
        ("\"quoted key\": v", .text("v"))
    ])
    func readsOneLineValues(line: String, value: FrontMatterFields.Value) throws {
        let fields = try #require(FrontMatterFields(reading: "---\n\(line)\n---"))
        #expect(fields.fields.map(\.value) == [value])
    }

    @Test(arguments: [
        ("about: |", FrontMatterFields.Value.text("")),
        ("about: |\n  one\n  two", .text("one\ntwo")),
        ("about: |\n  \n  one", .text("\none")),
        ("about: |- # note\n    one\n\n    # not a comment\n      two\n  \n", .text("one\n\n# not a comment\n  two")),
        ("about: |\n\n  one", .text("\none")),
        ("about: |\n  one\n   \n  two", .text("one\n \ntwo")),
        ("about: >\n  one\n  two", .fixed("> one two")),
        ("about: |+\n  one", .fixed("|+ one")),
        ("about: |2\n   one", .fixed("|2 one")),
        ("about: |\n    one\n  two", .fixed("| one two")),
        ("about: |\n    \n  one", .fixed("| one")),
        ("about: |\n\tone", .fixed("| one")),
        ("about: |\n  \tone", .fixed("| one")),
        ("about: |\n  a\tb", .text("a\tb")),
        ("tags: |\n  a", .fixed("| a"))
    ])
    func readsLiteralBlocks(yaml: String, value: FrontMatterFields.Value) throws {
        let fields = try #require(FrontMatterFields(reading: "---\n\(yaml)\n---"))
        #expect(fields.fields.map(\.value) == [value])
    }

    @Test(arguments: [
        ("tags: [travel, japan]", ["travel", "japan"]),
        ("tags: [ travel,japan ]", ["travel", "japan"]),
        ("tags: [\"a, b\", 'c']", ["a, b", "c"]),
        ("tags: []", []),
        ("tags: [a, A, b,]", ["a", "b"]),
        ("tags: travel, japan", ["travel", "japan"]),
        ("tags: \"travel, japan\"", ["travel", "japan"]),
        ("tags: solo", ["solo"]),
        ("tags: travel japan", ["travel", "japan"]),
        ("tags: [it's, b]", ["it's", "b"]),
        ("tags: [rock 'n roll, b] # c", ["rock 'n roll", "b"]),
        ("tags: ['it''s #1', b] # c", ["it's #1", "b"]),
        ("tags: [\"say \\\" #hi\", b] # c", ["say \" #hi", "b"]),
        ("tags: [\"a\\nb\", c]", ["c"]),
        ("tags: null", []),
        ("tags:", []),
        ("Tags:\n  - travel\n  - 'japan'  \n  # later\n  - food", ["travel", "japan", "food"]),
        ("tags:\n- travel\n- japan", ["travel", "japan"])
    ])
    func readsTags(yaml: String, tags: [String]) throws {
        let fields = try #require(FrontMatterFields(reading: "---\n\(yaml)\n---"))
        #expect(fields.tags == tags)
        #expect(fields.tagField != nil)
    }

    @Test(arguments: [
        "tags: \"a\\nb\"", "tags:\n  - \"a\\nb\"", "tags: [a, [b]]", "tags:\n  - a\n  - b: c", "tags:\n  - a\n    - b", "tags: {a: b}", "tags: [a, b"
    ])
    func tagsItCantEditAreFixed(yaml: String) throws {
        let fields = try #require(FrontMatterFields(reading: "---\n\(yaml)\n---"))
        #expect(fields.tagField == nil)
        #expect(fields.tags.isEmpty)
        #expect(fields.fields.count == 1)
    }

    @Test
    func continuedValuesOwnTheirLines() throws {
        let text = "---\n# lead\ntitle: A\nabout: |\n  one\n\n  # not a comment\n  two\nlinks:\n  - a\n  - b\n\n# end\n..."
        let fields = try #require(FrontMatterFields(reading: text))
        #expect(fields.fields.map(\.key) == ["title", "about", "links"])
        #expect(fields.fields.map(\.value) == [.text("A"), .text("one\n\n# not a comment\ntwo"), .fixed("- a - b")])
        #expect(fields.fields.map(\.lines) == [2..<3, 3..<8, 8..<11])
        #expect(fields.title == "A")
    }

    @Test(arguments: [
        "title: x",
        "---\ntitle: x",
        "---\n- a\n- b\n---",
        "---\n  indented: x\n---",
        "---\nplain text\n---",
        "---\n[a, b]\n---",
        "---\ntitle: x\n- a\n---",
        "---\n? complex\n---"
    ])
    func readsOnlyAMappingOfFields(text: String) {
        #expect(FrontMatterFields(reading: text) == nil)
    }

    @Test
    func readsAtMostAHundredFields() {
        let keys = (0..<FrontMatterFields.fieldLimit).map { "k\($0): v" }
        #expect(FrontMatterFields(reading: "---\n" + keys.joined(separator: "\n") + "\n---")?.fields.count == 100)
        #expect(FrontMatterFields(reading: "---\n" + (keys + ["one: more"]).joined(separator: "\n") + "\n---") == nil)
    }

    @Test(arguments: [
        ("title: \"  \"", nil),
        ("title: |\n  x", "x"),
        ("title: |-\n  Kyoto\n\n  in November ", "Kyoto in November"),
        ("Title: Kyoto in November", "Kyoto in November"),
        ("name: x", nil)
    ] as [(String, String?)])
    func titleIsTheTitleFieldsText(yaml: String, title: String?) throws {
        #expect(try #require(FrontMatterFields(reading: "---\n\(yaml)\n---")).title == title)
    }
}

extension FrontMatterFieldsTests {
    @Test
    func fieldIDsCountRepeatedKeys() throws {
        let fields = try #require(FrontMatterFields(reading: "---\nx: 1\ny: 2\nx: 3\n---"))
        #expect(fields.fields.map(\.id) == [.init(key: "x", occurrence: 0), .init(key: "y", occurrence: 0), .init(key: "x", occurrence: 1)])
    }
}
