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

    /// Whether `url` is a Markdown file, following a symlink to what it names: a broken link, or one to a folder, isn't.
    public static func isMarkdownFile(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return isMarkdown(url) && FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}
