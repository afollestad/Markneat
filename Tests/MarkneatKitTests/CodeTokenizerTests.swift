import Foundation
import Testing

@testable import MarkneatKit

struct CodeTokenizerTests {
    /// Each token as its kind and the text it covers.
    private func tokens(_ source: String, _ language: String) -> [String] {
        let text = source as NSString
        return CodeTokenizer.tokens(in: source, language: CodeTokenizer.language(named: language)!).map { token in
            "\(token.kind):\(text.substring(with: token.range))"
        }
    }

    @Test(arguments: [
        ("swift", "swift"), ("Swift", "swift"), ("  PY ", "python"), ("js", "javascript"), ("TSX", "tsx"),
        ("zsh", "bash"), ("rb", "ruby"), ("golang", "go"), ("rs", "rust"), ("kts", "kotlin"), ("yml", "yaml"),
        ("c++", "cpp"), ("Objective-C", "objectivec"), ("htm", "html"), ("plist", "xml"), ("swift title=a.swift", "swift")
    ])
    func languageLookupFollowsAliasesAndIgnoresCase(name: String, canonical: String) {
        let language = CodeTokenizer.language(named: name)
        #expect(language != nil)
        #expect(language == CodeTokenizer.language(named: canonical))
    }

    @Test(arguments: [nil, "", "   ", "markdown", "brainfuck"])
    func unknownLanguagesResolveToNil(name: String?) {
        #expect(CodeTokenizer.language(named: name) == nil)
    }

    @Test
    func keywordsMatchWholeIdentifiers() {
        #expect(tokens("let letter = nil; inout_ = self.isLet", "swift") == ["keyword:let", "keyword:nil", "keyword:self"])
    }

    @Test
    func stringsHonorEscapesAndUnterminatedOnesEndWithTheirLine() {
        #expect(tokens(#"x = "a \"b\" \\" + 'c\'d'"#, "javascript") == [#"string:"a \"b\" \\""#, #"string:'c\'d'"#])
        #expect(tokens("let s = \"open\nlet t", "swift") == ["keyword:let", "string:\"open", "keyword:let"])
    }

    @Test
    func lineAndBlockCommentsHideTheirContents() {
        let source = "let a // let b\n/* let c\n \"d\" */ let e"
        #expect(tokens(source, "swift") == [
            "keyword:let", "comment:// let b", "comment:/* let c\n \"d\" */", "keyword:let"
        ])
        #expect(tokens("let a /* never closed\nlet b", "swift") == ["keyword:let", "comment:/* never closed\nlet b"])
    }

    @Test
    func numbersStandAloneWithTheirSuffixes() {
        #expect(tokens("42 3.14 0xFF 1_000 1e-3 2.5f abc123 x.0 1...5", "swift") == [
            "number:42", "number:3.14", "number:0xFF", "number:1_000", "number:1e-3", "number:2.5f", "number:0",
            "number:1", "number:5"
        ])
    }

    @Test
    func swiftAttributes() {
        #expect(tokens("@MainActor final class A { @Published var b }", "swift") == [
            "attribute:@MainActor", "keyword:final", "keyword:class", "attribute:@Published", "keyword:var"
        ])
    }

    @Test
    func pythonDecoratorsAndTripleQuotedStrings() {
        let source = "@functools.wraps\ndef f():\n    \"\"\"Doc \"quoted\"\n    # not a comment\"\"\"\n    return f'{x}' # done"
        #expect(tokens(source, "python") == [
            "attribute:@functools.wraps", "keyword:def", "string:\"\"\"Doc \"quoted\"\n    # not a comment\"\"\"",
            "keyword:return", "string:f'{x}'", "comment:# done"
        ])
    }

    @Test
    func jsonKeysAreStringsBeforeAColon() {
        #expect(tokens(#"{"a": "b", "n" : -1.5, "t": [true, null]}"#, "json") == [
            #"key:"a""#, #"string:"b""#, #"key:"n""#, "number:1.5", #"key:"t""#, "keyword:true", "keyword:null"
        ])
    }

    @Test
    func yamlKeysAndComments() {
        let source = "name: app # main\nitems:\n  - path.to/key: \"v\"\n  - url: http://x#y\nempty: ~\nsay: don't"
        #expect(tokens(source, "yaml") == [
            "key:name", "comment:# main", "key:items", "key:path.to/key", #"string:"v""#, "key:url", "key:empty",
            "keyword:~", "key:say"
        ])
    }

    @Test
    func htmlTagsAttributesCommentsAndEntities() {
        let source = "<!DOCTYPE html>\n<p class=\"x\" data-id='1'>Don't &amp; <!-- c --></p>"
        #expect(tokens(source, "html") == [
            "tag:<!DOCTYPE html>", "tag:<p", "key:class", #"string:"x""#, "key:data-id", "string:'1'", "tag:&amp;",
            "comment:<!-- c -->", "tag:</p"
        ])
    }

    @Test
    func cssPropertiesInsideRulesOnly() {
        let source = "a:hover { color: #fff; margin: -10px 50%; background: url(\"x.png\") !important; }"
        #expect(tokens(source, "css") == [
            "key:color", "number:#fff", "key:margin", "number:10px", "number:50%", "key:background", "keyword:url",
            #"string:"x.png""#, "keyword:important"
        ])
        #expect(tokens("@media screen { --accent: 1em }", "css") == ["keyword:@media", "key:--accent", "number:1em"])
    }

    @Test
    func sqlKeywordsIgnoreCase() {
        #expect(tokens("SELECT name, COUNT(*) from users Where id = 'a''b' -- note", "sql") == [
            "keyword:SELECT", "keyword:COUNT", "keyword:from", "keyword:Where", "string:'a'", "string:'b'",
            "comment:-- note"
        ])
    }

    @Test
    func bashVariablesAndBoundedComments() {
        #expect(tokens("echo $HOME ${PATH} \"$x\" $1 a#b # c", "bash") == [
            "keyword:$HOME", "keyword:${PATH}", #"string:"$x""#, "keyword:$1", "comment:# c"
        ])
    }

    @Test
    func cPreprocessorDirectives() {
        #expect(tokens("#include <stdio.h>\n  # define N 2\nint x = N # 1;", "c") == [
            "attribute:#include", "string:<stdio.h>", "attribute:# define", "number:2", "keyword:int", "number:1"
        ])
    }

    @Test(arguments: [
        ("rust", "#[derive(Debug)]\nfn f<'a>() {}", ["attribute:#[derive(Debug)]", "keyword:fn"]),
        ("toml", "[[bin]]\nname = \"x\"\na.b = 1979-05-27T07:32:00Z", [
            "tag:[[bin]]", "key:name", #"string:"x""#, "key:a.b", "number:1979-05-27T07:32:00Z"
        ]),
        ("ruby", "puts :sym, A::B, key: 1", ["keyword::sym", "number:1"]),
        ("go", "s := `raw\n\\n` // c", ["string:`raw\n\\n`", "comment:// c"]),
        ("tsx", "const t = `a ${b}\nc`; <p>Don't</p>", ["keyword:const", "string:`a ${b}\nc`"]),
        ("kotlin", "@JvmStatic fun f() = \"\"\"raw \\\"\"\"", ["attribute:@JvmStatic", "keyword:fun", #"string:"""raw \""""#]),
        // A regular expression where a value starts, read whole, so its `/*` and quotes open nothing. After a value, `/`
        // divides; after JSX's `<`, it closes a tag.
        ("javascript", #"let re = /\/*/g; f(/"[/]/) // c"#, ["keyword:let", #"string:/\/*/g"#, #"string:/"[/]/"#, "comment:// c"]),
        ("javascript", "x = a / b / 2; return /x/i", ["number:2", "keyword:return", "string:/x/i"]),
        ("jsx", "<b>a</b> is <i>b</i> /* c */", ["comment:/* c */"]),
        // A self-closing tag after an expression, an element's text, TypeScript's non-null `!`, and `++` all end a
        // value, which `/` then divides; `!` before a value and an arrow's `>` start one.
        ("tsx", #"<Icon name={x} /> <a href="/docs">Docs</a> {/* note */}"#, [#"string:"/docs""#, "comment:/* note */"]),
        ("jsx", "<Trans>/settings</Trans> x => /re/", ["string:/re/"]),
        // A word JSX text shares with a keyword that takes a value, and a `//` comment the `/` before can't close on.
        ("jsx", "<button>Sign in / Register</button> {/* note */}", ["keyword:in", "comment:/* note */"]),
        ("javascript", "x = a + / 2; // half", ["number:2", "comment:// half"]),
        // A shebang's `!` ends no value.
        ("javascript", "#!/usr/bin/env node\nconst x = 1", ["keyword:const", "number:1"]),
        ("typescript", "const mid = width! / 2; // center", ["keyword:const", "number:2", "comment:// center"]),
        ("javascript", #"if (!/^\d+$/.test(v)) i++ / n / 2"#, ["keyword:if", #"string:/^\d+$/"#, "number:2"]),
        // Unclosed on its line it divides, and the line after reads as ever.
        ("javascript", "f(/a\\\nb/ 'x')", ["string:'x'"]),
        // A character literal, which a lifetime or label isn't.
        ("rust", #"let q = '"'; let e = '\''; fn f<'a>(s: &'a u8) { 'outer: loop {} }"#, [
            "keyword:let", #"string:'"'"#, "keyword:let", #"string:'\''"#, "keyword:fn", "keyword:loop"
        ]),
        ("rust", #"let u = '\u{1F600}'; let p = '👋';"#, ["keyword:let", #"string:'\u{1F600}'"#, "keyword:let", "string:'👋'"])
    ])
    func languageSpecificConstructs(language: String, source: String, expected: [String]) {
        #expect(tokens(source, language) == expected)
    }

    @Test
    func rangesCountUTF16UnitsAfterEmojiAndCJK() {
        let source = "let 👋🏽 = \"日本\" // 漢字\nlet"
        let found = CodeTokenizer.tokens(in: source, language: CodeTokenizer.language(named: "swift")!)
        #expect(found == [
            CodeToken(range: NSRange(location: 0, length: 3), kind: .keyword),
            CodeToken(range: NSRange(location: 11, length: 4), kind: .string),
            CodeToken(range: NSRange(location: 16, length: 5), kind: .comment),
            CodeToken(range: NSRange(location: 22, length: 3), kind: .keyword)
        ])
    }

    /// Every language, over every prefix of text holding each one's constructs (so each is cut off at every point), a
    /// `\r\n`, a lone `\` at the end, and a surrogate a prefix leaves unpaired: tokens stay sorted, disjoint, and within
    /// the text.
    @Test(arguments: CodeLanguage.Name.allCases)
    func tokensAreSortedAndDisjoint(name: CodeLanguage.Name) {
        let source = """
            #include <x> // c\r
            @attr "s\\"" 'q' `t` 0x1F 2.5 key: v '"' 'a /\\/*/g x / 2
            <tag a="1">&amp;</tag> <!-- m --> f(/[/]/)
            [table] k = \"""multi
            line\""" /* block */ $VAR #[rust] :sym -- sql '\\u{1F600}'
            日本 👋 a { b: #abc; } \\
            """
        let units = Array(source.utf16)
        #expect(units.contains(where: UTF16.isLeadSurrogate))
        var tokenized = 0
        for end in 1...units.count {
            // The units as they are, unpaired surrogate and all, as a text view's storage holds them.
            let text = NSString(characters: units, length: end) as String
            let found = CodeTokenizer.tokens(in: text, language: CodeLanguage(name: name))
            for (previous, next) in zip(found, found.dropFirst()) where NSMaxRange(previous.range) > next.range.location {
                Issue.record("\(name): tokens overlap at \(next.range) in the first \(end) units")
            }
            if !found.allSatisfy({ $0.range.length > 0 && NSMaxRange($0.range) <= end }) {
                Issue.record("\(name): a token reaches past the first \(end) units")
            }
            tokenized += found.isEmpty ? 0 : 1
        }
        #expect(tokenized > units.count / 2)
    }

    /// A ~40 KB block, the size a keystroke in a long code block retokenizes; no timing assertion, which would flake.
    @Test
    func largeBlockTokenizesInOnePass() {
        let line = "    let value = compute(\"name\", 42, flag: true) /* why */ // a note that runs on about the value here\n"
        let source = "func large() {\n" + String(repeating: line, count: 400) + "}\n"
        #expect(source.utf16.count > 40_000)
        let found = CodeTokenizer.tokens(in: source, language: CodeTokenizer.language(named: "swift")!)
        #expect(found.count == 1 + 400 * 6)
    }

    @Test
    func textPastTheCapGetsNoTokens() {
        let source = String(repeating: "let ", count: CodeTokenizer.maximumLength / 4 + 1)
        #expect(CodeTokenizer.tokens(in: source, language: CodeTokenizer.language(named: "swift")!).isEmpty)
        #expect(CodeTokenizer.tokens(in: "", language: CodeTokenizer.language(named: "swift")!).isEmpty)
    }
}
