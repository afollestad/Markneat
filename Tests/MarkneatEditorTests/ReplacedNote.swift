import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A note's document as the app's session keeps it, and what the app shows it with, in views made, updated, and dropped as
/// SwiftUI does.
@MainActor
final class ReplacedNote {
    struct Shown {
        let list: BlockListView
        let binding: RenderedEditorBinding

        var engine: BlockListEngine { list.engine }
    }

    let window = NSWindow(
        contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    let controller = EditorController()
    var document: MarkdownDocument
    private var isLocked = false
    private var generation = 1
    var theme = EditorTheme(textSize: 14, accent: EditorWindowTests.accent)
    var isEditable = true
    var allowsWritingTools = true
    var imageDirectory: URL?
    var allowsRemoteImages = false
    var showsGoneImages = false
    var wholeFileBytes: Int?

    var markdown: String {
        String(utf8: MarkdownSerializer.serialize(document).bytes)
    }

    private var inputs: RenderedEditorInputs {
        RenderedEditorInputs(
            document: isLocked ? nil : document,
            generation: generation,
            wholeFileBytes: wholeFileBytes,
            theme: theme,
            isEditable: isEditable,
            allowsWritingTools: allowsWritingTools,
            imageDirectory: imageDirectory,
            allowsRemoteImages: allowsRemoteImages,
            showsGoneImages: showsGoneImages,
            controller: controller
        )
    }

    init(_ markdown: String) {
        document = MarkdownParser.parse(SourceBuffer(markdown))
        window.isReleasedWhenClosed = false
        controller.commit = { [unowned self] change, _ in
            guard controller.documentGeneration == generation else {
                return nil
            }
            change(&document)
            generation += 1
            controller.documentGeneration = generation
            return document
        }
    }

    func make(inWindow: Bool = true, sized: Bool = true) -> Shown {
        let shown = Shown(list: BlockListView(theme: theme), binding: RenderedEditorBinding(controller: controller))
        shown.engine.imageStore = ImageStore()
        shown.binding.make(shown.engine, showing: inputs)
        guard inWindow else {
            return shown
        }
        window.contentView?.addSubview(shown.list)
        if sized {
            shown.list.frame = CGRect(x: 0, y: 0, width: 520, height: 400)
            window.layoutIfNeeded()
            shown.list.tile()
        }
        return shown
    }

    func update(_ shown: Shown) {
        shown.binding.update(shown.engine, showing: inputs)
    }

    func drop(_ shown: Shown) {
        shown.list.removeFromSuperview()
        shown.binding.dismantle(shown.engine)
    }

    /// Gives the session the document it wrote, of the same generation (`DocumentSession.applySaved`).
    func save() {
        document = MarkdownSerializer.serialize(document).document
    }

    func reload(_ markdown: String) {
        document = MarkdownParser.parse(SourceBuffer(markdown))
        generation += 1
    }

    func lock() {
        isLocked = true
        generation += 1
    }

    func type(_ text: String) {
        let view = window.firstResponder as? TextBlockView
        view?.insertText(text, replacementRange: view?.selectedRange() ?? NSRange(location: 0, length: 0))
    }

    func press(_ selector: Selector) {
        window.firstResponder?.doCommand(by: selector)
    }

    func compose(_ text: String) throws {
        let view = try #require(window.firstResponder as? TextBlockView)
        view.setMarkedText(
            text,
            selectedRange: NSRange(location: (text as NSString).length, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    func close() {
        window.close()
    }
}
