import AppKit
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// The rendered document in SwiftUI: `BlockListView` showing its inputs (`RenderedEditorBinding`).
package struct MarkdownEditorView: NSViewRepresentable {
    let inputs: RenderedEditorInputs

    package init(_ inputs: RenderedEditorInputs) {
        self.inputs = inputs
    }

    package func makeNSView(context: Context) -> BlockListView {
        let view = BlockListView(theme: inputs.theme)
        context.coordinator.make(view.engine, showing: inputs)
        // Once its file's controller is attached, whose ignored words the blocks shown take: before, each would be
        // checked again as it's attached.
        view.checkText(spelling: inputs.checksSpelling, grammar: inputs.checksGrammar)
        return view
    }

    package func updateNSView(_ view: BlockListView, context: Context) {
        context.coordinator.update(view.engine, showing: inputs)
        view.checkText(spelling: inputs.checksSpelling, grammar: inputs.checksGrammar)
    }

    package static func dismantleNSView(_ view: BlockListView, coordinator: RenderedEditorBinding) {
        coordinator.dismantle(view.engine)
    }

    package func makeCoordinator() -> RenderedEditorBinding {
        RenderedEditorBinding(controller: inputs.controller)
    }
}
