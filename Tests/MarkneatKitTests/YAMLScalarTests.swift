import Testing

@testable import MarkneatKit

struct YAMLScalarTests {
    @Test(arguments: [
        ("plain", "plain"), ("-5", "-5"), ("", "\"\""), (" lead", "\" lead\""), ("a: b", "\"a: b\""), ("a #b", "\"a #b\""),
        ("#tag", "\"#tag\""), ("- x", "\"- x\""), ("end:", "\"end:\""), ("say \"hi\"\\", "say \"hi\"\\"), ("line\nbreak", "\"line\\nbreak\""),
        ("[x]", "\"[x]\""), ("@me", "\"@me\""), ("null", "\"null\""), ("~", "\"~\"")
    ])
    func plainValuesAreQuotedOnlyWhenTheyWouldReadDifferently(value: String, written: String) {
        #expect(YAMLScalar.encode(value, style: .plain) == written)
    }

    @Test(arguments: [("a,b", "a,b", "\"a,b\""), ("x]", "x]", "\"x]\""), ("{y}", "\"{y}\"", "\"{y}\"")])
    func flowItemsQuoteFlowIndicators(value: String, block: String, flow: String) {
        #expect(YAMLScalar.encode(value, style: .plain) == block)
        #expect(YAMLScalar.encode(value, style: .plain, inFlow: true) == flow)
    }

    @Test(arguments: ["plain", "it's", "a: b", "tab\there", "\u{1}", "é \"q\" \\"])
    func encodedValuesReadBack(value: String) throws {
        for style in [YAMLScalar.Style.plain, .single, .double] {
            let fields = try #require(FrontMatterFields(reading: "---\nk: \(YAMLScalar.encode(value, style: style))\n---"))
            #expect(fields.fields.first?.value == .text(value), "\(style)")
        }
    }
}
