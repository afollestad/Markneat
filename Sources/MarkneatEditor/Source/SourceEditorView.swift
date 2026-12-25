import AppKit
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// Source mode: the Markdown as text, colored on screen by `SourceHighlighter`. One TextKit 1 view with non-contiguous
/// layout, so only what's shown is laid out, whatever the file's size.
public struct SourceEditorView: NSViewRepresentable {
    let controller: SourceEditorController
    let isEditable: Bool
    /// `BlockListEngine.allowsWritingTools`.
    let allowsWritingTools: Bool
    /// The file's folder, which images inserted are brought beside; none for a file that has none yet.
    let imageDirectory: URL?
    let fontSize: CGFloat
    let checksSpelling: Bool
    let checksGrammar: Bool
    let theme: SourceTheme

    public init(
        controller: SourceEditorController,
        isEditable: Bool,
        allowsWritingTools: Bool,
        imageDirectory: URL?,
        fontSize: CGFloat,
        checksSpelling: Bool,
        checksGrammar: Bool,
        theme: SourceTheme
    ) {
        self.controller = controller
        self.isEditable = isEditable
        self.allowsWritingTools = allowsWritingTools
        self.imageDirectory = imageDirectory
        self.fontSize = fontSize
        self.checksSpelling = checksSpelling
        self.checksGrammar = checksGrammar
        self.theme = theme
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = SourceScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = SourceTextView(frame: .zero, textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        // Predictions and math results show as marked text, which would pass for a composition (`isComposing`).
        textView.inlinePredictionType = .no
        textView.mathExpressionCompletionType = .no
        textView.textContainerInset = EditorMetrics.sourceTextInset
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textColor = theme.textColor
        textView.setAccessibilityLabel("Markdown source")
        scrollView.documentView = textView

        let coordinator = context.coordinator
        let highlighter = SourceHighlighter(host: textView, theme: theme)
        coordinator.highlighter = highlighter
        textView.highlighter = highlighter
        textView.delegate = coordinator
        storage.delegate = coordinator
        textView.controller = controller
        apply(to: textView, coordinator: coordinator)
        controller.host = textView
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? SourceTextView else {
            return
        }
        textView.controller = controller
        // Never from another view: SwiftUI also updates one that's leaving, after its replacement took over.
        if context.coordinator.controller !== controller || controller.host == nil {
            controller.host = textView
        }
        apply(to: textView, coordinator: context.coordinator)
    }

    public static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        if let textView = scrollView.documentView as? SourceTextView {
            coordinator.controller.detach(textView)
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    private func apply(to textView: SourceTextView, coordinator: Coordinator) {
        coordinator.controller = controller
        textView.isEditable = isEditable
        textView.writingToolsBehavior = allowsWritingTools ? .default : .none
        textView.imageDirectory = imageDirectory
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if textView.font != font {
            textView.font = font
            textView.typingAttributes[.font] = font
        }
        if textView.isContinuousSpellCheckingEnabled != checksSpelling {
            textView.isContinuousSpellCheckingEnabled = checksSpelling
        }
        if textView.isGrammarCheckingEnabled != checksGrammar {
            textView.isGrammarCheckingEnabled = checksGrammar
        }
        coordinator.highlighter?.theme = theme
    }

    /// Implements no `textShouldEndEditing(_:)`: `SourceTextView.resignFirstResponder` lands a composition before calling
    /// `super`, so a refusal there would keep the keyboard in a view whose composition was already cut short.
    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var controller: SourceEditorController
        var highlighter: SourceHighlighter?

        init(controller: SourceEditorController) {
            self.controller = controller
        }

        public func textDidChange(_ notification: Notification) {
            controller.onTextChange?()
        }

        /// Called as edits are processed, on the main thread: TextKit edits a text view's storage there, and this
        /// storage belongs to one.
        public nonisolated func textStorage(
            _ textStorage: NSTextStorage,
            didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange,
            changeInLength delta: Int
        ) {
            let length = textStorage.length
            MainActor.assumeIsolated {
                highlighter?.storageEdited(editedMask, range: editedRange, changeInLength: delta, length: length)
            }
        }
    }
}

/// Source mode's scroll view, whose find bar's field undoes its own typing alone, never the window's (which holds the
/// sidebar's file steps); the text view keeps its own history (`SourceTextView`).
final class SourceScrollView: NSScrollView {
    private let fieldsUndoManager = UndoManager()

    override var undoManager: UndoManager? {
        fieldsUndoManager
    }
}
