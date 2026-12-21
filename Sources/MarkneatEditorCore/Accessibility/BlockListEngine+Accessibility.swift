import Foundation
import MarkneatKit

/// What both apps' canvases give VoiceOver beyond the text: the Actions at the caret, and the headings its rotor finds.
extension BlockListEngine {
    package struct CaretAction {
        package let name: String
        package let perform: () -> Bool
    }

    /// What VoiceOver's Actions offer at the caret.
    package func caretActions() -> [CaretAction] {
        guard isEditable, let document, let caret = caretPosition() ?? selection?.focus, caret.index < document.leaves.count else {
            return sketchActions()
        }
        var actions: [CaretAction] = []
        let leaf = document.leaves[caret.index]
        if let depth = leaf.containers.frames.lastIndex(where: { $0.listItem?.task != nil }),
           let checked = leaf.containers.frames[depth].listItem?.task {
            actions.append(CaretAction(name: checked ? "Uncheck" : "Check") { [weak self] in
                guard let self, toggleTask(atLeaf: caret.index, depth: depth) else {
                    return false
                }
                // The box isn't in the text, so its change is told, not read: after the action, as the Mac's VoiceOver
                // speaks over what's said while its Actions menu is open.
                DispatchQueue.main.async { [weak self] in
                    self?.host.announce(checked ? "Unchecked" : "Checked")
                }
                return true
            })
        }
        if BlockListEngine.isTableRow(leaf.kind) {
            for command in TableCommand.allCases where canApplyTableCommand(command) {
                actions.append(CaretAction(name: command.title) { [weak self] in
                    self?.applyTableCommand(command)
                    return true
                })
            }
        }
        return actions + sketchActions()
    }

    /// The first heading past leaf `from`, going `forward` or back, whose text holds `filter` (any, when it's empty),
    /// read a run of leaves at a time.
    package nonisolated static func heading(after from: Int, forward: Bool, in document: MarkdownDocument, matching filter: String) -> Int? {
        let count = document.leaves.count
        let chunk = 512
        var next = forward ? from + 1 : from - 1
        while forward ? next < count : next >= 0 {
            let range = forward ? next..<min(next + chunk, count) : max(next - chunk + 1, 0)..<(next + 1)
            let leaves = document.leaves.elements(in: range)
            for offset in forward ? Array(leaves.indices) : leaves.indices.reversed() {
                guard case .heading = leaves[offset].kind else {
                    continue
                }
                let index = range.lowerBound + offset
                if filter.isEmpty || DocumentText(document).text(ofLeaf: index).localizedCaseInsensitiveContains(filter) {
                    return index
                }
            }
            next = forward ? range.upperBound : range.lowerBound - 1
        }
        return nil
    }
}
