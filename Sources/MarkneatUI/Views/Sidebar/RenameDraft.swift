import Foundation
import MarkneatKit

/// What an in-place rename edits: a note's name without its extension, which shows fixed beside the field.
package struct RenameDraft {
    /// The editable part, as the field starts.
    package let stem: String
    /// Empty for a folder or another file, whose whole name is editable.
    package let suffix: String

    package init(node: FileTreeNode) {
        let ext = (node.name as NSString).pathExtension
        if node.kind == .markdown, !ext.isEmpty {
            stem = (node.name as NSString).deletingPathExtension
            suffix = "." + ext
        } else {
            stem = node.name
            suffix = ""
        }
    }

    /// The name `text` commits; an empty one keeps the old name (`WorkspaceWindowModel.endRename`).
    package func name(_ text: String) -> String {
        // Untouched, a name ending in a space the trim below would drop is still unchanged.
        if text == stem {
            return stem + suffix
        }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An extension typed out stands, rather than doubling: Kit keeps any Markdown one.
        guard !text.isEmpty, !suffix.isEmpty, !MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: text)) else {
            return text
        }
        return text + suffix
    }
}
