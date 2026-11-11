import Foundation

/// The file types Markneat treats as Markdown.
///
/// `Resources/Info.plist` declares the same extensions under `UTImportedTypeDeclarations`; keep the two in step.
public enum MarkdownFileTypes {
    /// The uniform type identifier for Markdown. macOS 26 has no `UTType.markdown`, so the app imports this one.
    public static let typeIdentifier = "net.daringfireball.markdown"

    public static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]

    public static func isMarkdown(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }
}
