import Foundation

/// Decides which inline HTML tags render as formatting rather than as raw source, and what they mean.
///
/// Markdown authors mix in `<u>`, `<b>`, `<br>`, `<a href>`, and `<img>`; those render like their Markdown
/// equivalents. Any other tag stays visible as raw source, so nothing is silently hidden.
public enum HTMLInlinePairer {
    /// Tags that open and close a formatted run.
    public enum PairedStyle: Sendable, Hashable {
        case strong
        case emphasis
        case strikethrough
        case underline
        case code
        case link
    }

    static let pairedTags: [String: PairedStyle] = [
        "b": .strong,
        "strong": .strong,
        "i": .emphasis,
        "em": .emphasis,
        "del": .strikethrough,
        "s": .strikethrough,
        "strike": .strikethrough,
        "u": .underline,
        "ins": .underline,
        "code": .code,
        "a": .link
    ]

    public static func pairedStyle(of tag: HTMLTag) -> PairedStyle? {
        pairedTags[tag.name]
    }
}
