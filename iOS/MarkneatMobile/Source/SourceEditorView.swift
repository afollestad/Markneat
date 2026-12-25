import MarkneatEditorCore
import SwiftUI
import UIKit

/// Source mode: the Markdown as text, colored on screen by `SourceHighlighter`.
struct SourceEditorView: UIViewRepresentable {
    let controller: SourceEditorController
    let isEditable: Bool
    /// `BlockListEngine.allowsWritingTools`.
    let allowsWritingTools: Bool
    /// The file's folder, which images inserted are brought beside.
    let imageDirectory: URL?
    let fontSize: CGFloat
    let checksSpelling: Bool
    let theme: SourceTheme
    var makeKeyboardBar: (() -> UIView)?

    func makeUIView(context: Context) -> SourceTextView {
        let textView = SourceTextView(theme: theme)
        textView.keyboardBar = makeKeyboardBar?()
        textView.delegate = context.coordinator
        textView.controller = controller
        apply(to: textView, coordinator: context.coordinator)
        controller.host = textView
        return textView
    }

    func updateUIView(_ textView: SourceTextView, context: Context) {
        textView.controller = controller
        // Never from another view: SwiftUI also updates one that's leaving, after its replacement took over.
        if context.coordinator.controller !== controller || controller.host == nil {
            controller.host = textView
        }
        apply(to: textView, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ textView: SourceTextView, coordinator: Coordinator) {
        coordinator.controller.detach(textView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    private func apply(to textView: SourceTextView, coordinator: Coordinator) {
        coordinator.controller = controller
        textView.takesEdits = isEditable
        let writingTools: UIWritingToolsBehavior = allowsWritingTools ? .default : .none
        if textView.writingToolsBehavior != writingTools {
            textView.writingToolsBehavior = writingTools
            textView.rereadInputTraits()
        }
        textView.imageDirectory = imageDirectory
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if textView.font != font {
            textView.font = font
            textView.typingAttributes[.font] = font
        }
        let spelling: UITextSpellCheckingType = checksSpelling ? .yes : .no
        if textView.spellCheckingType != spelling {
            textView.spellCheckingType = spelling
        }
        textView.highlighter?.theme = theme
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var controller: SourceEditorController

        init(controller: SourceEditorController) {
            self.controller = controller
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? SourceTextView)?.textDidChange()
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            EditorEditMenu.menu(suggestedActions, adding: textView.isEditable ? controller.contextMenuItems?() ?? [] : [])
        }
    }
}
