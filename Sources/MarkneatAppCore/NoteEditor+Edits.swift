import Foundation
import MarkneatKit

/// The watch's light edits, each made against the blocks `reading` shows.
extension NoteEditor {
    package enum Addition: Sendable, CaseIterable {
        case paragraph
        case task
        /// The next item of the list the note ends with, or a bulleted list's first.
        case listItem
    }

    /// Whether an edit lands: the session takes edits, and the blocks it names are still the ones read.
    package var canEdit: Bool {
        takesEdits && readGeneration == session.contentGeneration
    }

    /// Ticks or clears the box of the task item `block` opens at `depth` of its containers, as a click on it does.
    @discardableResult
    package func toggleTask(in block: ReadingBlock, at depth: Int) -> Bool {
        guard let leaf = block.leaf, block.containers.indices.contains(depth), case .item(.task?) = block.containers[depth] else {
            return false
        }
        return edit { document in
            let frames = document.leaves[leaf].containers.frames
            guard frames.indices.contains(depth), let checked = frames[depth].listItem?.task else {
                return
            }
            document.setTask(!checked, ofItemAt: depth, around: leaf)
        }
    }

    /// Whether `block` shows a paragraph's or heading's text, which `replace(_:from:withMarkdown:)` changes.
    package func holdsEditableText(_ block: ReadingBlock) -> Bool {
        switch block.content {
        case .paragraph, .heading:
            break
        default:
            return false
        }
        guard let leaf = block.leaf, let document = session.document, leaf < document.leaves.count else {
            return false
        }
        return document.leaves[leaf].kind.holdsInlineMarkdown
    }

    /// `block`'s text as Markdown, to edit: a paragraph's or heading's, without the heading's `#`; `nil` for another
    /// block, or while edits wouldn't land.
    package func markdown(of block: ReadingBlock) -> String? {
        guard canEdit, let leaf = block.leaf, let document = session.document else {
            return nil
        }
        return Self.markdown(at: leaf, in: document)
    }

    /// Puts `markdown` in place of `block`'s text, `original` (`markdown(of:)`) when it was read, wherever that still is:
    /// at `block`'s place, or the one leaf holding it, as sync may have moved the blocks meanwhile.
    @discardableResult
    package func replace(_ block: ReadingBlock, from original: String, withMarkdown markdown: String) -> Bool {
        let text = Self.paragraph(markdown)
        // Unchanged, it isn't an edit, which would write the block anew (a heading's underline redrawn).
        guard text != Self.paragraph(original) else {
            return true
        }
        guard takesEdits, let index = block.leaf, let document = session.document,
              let leaf = Self.leaf(holding: original, near: index, in: document) else {
            return false
        }
        session.edit { document in
            document.replaceContent(at: leaf, with: .inline(InlineParser.parse(Array(text.utf8), references: document.references)))
            // Emptied, it no longer parts the lists around it.
            document.settleLists(around: leaf)
        }
        return true
    }

    /// Adds `markdown` at the note's end, outside any quote or list but the one a new item joins.
    @discardableResult
    package func append(_ markdown: String, as addition: Addition) -> Bool {
        let text = Self.paragraph(markdown)
        guard !text.isEmpty else {
            return false
        }
        return edit(namingBlocks: false) { document in
            let content = LeafContent.inline(InlineParser.parse(Array(text.utf8), references: document.references))
            let index = document.insert([(kind: .paragraph, content: content)], at: document.leaves.count, containers: .root).lowerBound
            switch addition {
            case .paragraph:
                break
            case .task:
                document.continueList(at: index, task: false)
            case .listItem:
                document.continueList(at: index, task: nil)
            }
        }
    }

    /// Saves the edits held over the conflict's change elsewhere, which it discards.
    package func keepMine() async {
        await session.keepMine()
    }

    /// Takes the conflict's change elsewhere, discarding the edits held over it.
    package func useTheirs() async {
        await session.useTheirs()
    }

    /// Whether an edit would be saved, which the session's `isEditable` alone doesn't say.
    private var takesEdits: Bool {
        session.isEditable && !isGone && !session.isDeleted && !session.hasConflict
    }

    private func edit(namingBlocks: Bool = true, _ change: (inout MarkdownDocument) -> Void) -> Bool {
        guard namingBlocks ? canEdit : takesEdits else {
            return false
        }
        session.edit(change)
        used()
        return true
    }

    private nonisolated static func leaf(holding original: String, near index: Int, in document: MarkdownDocument) -> Int? {
        if markdown(at: index, in: document) == original {
            return index
        }
        var holding: Int?
        for leaf in document.leaves.indices where markdown(at: leaf, in: document) == original {
            guard holding == nil else {
                return nil
            }
            holding = leaf
        }
        return holding
    }

    private nonisolated static func markdown(at leaf: Int, in document: MarkdownDocument) -> String? {
        guard leaf < document.leaves.count, document.leaves[leaf].kind.holdsInlineMarkdown,
              case .inline(let text) = document.content(at: leaf) else {
            return nil
        }
        return MarkdownSerializer.markdown(ofText: text, as: document.leaves[leaf].kind, references: document.references)
    }

    /// `markdown` as one paragraph's text: a blank line in it would end the paragraph, so it closes up.
    nonisolated static func paragraph(_ markdown: String) -> String {
        markdown.components(separatedBy: .newlines)
            .filter { !$0.allSatisfy(\.isWhitespace) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension LeafKind {
    nonisolated var holdsInlineMarkdown: Bool {
        switch self {
        case .paragraph, .heading:
            true
        default:
            false
        }
    }
}
