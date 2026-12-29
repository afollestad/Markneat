import MarkneatKit
import Testing

struct LinkTargetTests {
    @Test(arguments: [
        "www.apple.com",
        "apple.com",
        "docs.apple.com/swift/index.html",
        "example.com?q=1",
        "example.com#top",
        "example.com:8080/x",
        "my-site.co.uk",
        "my_blog.example.com/post",
        "münchen.de",
        "example.xn--p1ai",
        "WWW.Notes.md"
    ])
    func aTypedWebAddressGainsItsScheme(typed: String) {
        #expect(LinkTarget.destination(typed: typed) { _ in false } == "https://" + typed)
    }

    @Test(arguments: [
        "https://apple.com",
        "mailto:a@example.com",
        "tel:+1.555",
        "vscode://open",
        "a@example.com",
        "www.a@example.com",
        "localhost:3000",
        "192.168.1.10",
        "Other.md",
        "Other.MD#plan",
        "map.pdf",
        "archive.zip",
        "run.sh",
        "main.py",
        "main.c",
        "Tool.app",
        "index.html",
        "docs/guide.com",
        "./apple.com",
        "../apple.com",
        "/apple.com",
        "//apple.com",
        "~/apple.com",
        "#apple.com",
        "My Notes.com",
        "My%20Notes.com",
        "v1.2",
        "notes",
        "apple.com.",
        "www.",
        "www..com",
        "-draft.com",
        "draft-.com",
        "example.com:x",
        "[[Other.com]]"
    ])
    func anythingElseTypedStays(typed: String) {
        #expect(LinkTarget.destination(typed: typed) { _ in false } == typed)
    }

    /// Only the part before the first `/`, `?`, or `#` can be the file or folder.
    @Test
    func aTypedFileBesideTheNoteKeepsItsName() {
        let isBeside = { (name: String) in name == "plan.com" }
        #expect(LinkTarget.destination(typed: "plan.com", isBesideNote: isBeside) == "plan.com")
        #expect(LinkTarget.destination(typed: "plan.com/a.png", isBesideNote: isBeside) == "plan.com/a.png")
        #expect(LinkTarget.destination(typed: "plan.com#top", isBesideNote: isBeside) == "plan.com#top")
        #expect(LinkTarget.destination(typed: "a.com/plan.com", isBesideNote: isBeside) == "https://a.com/plan.com")
        #expect(LinkTarget.destination(typed: "www.plan.com") { _ in true } == "https://www.plan.com")
    }
}
