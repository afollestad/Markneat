import MarkneatEditorCore
import SwiftUI

/// The rendered document in SwiftUI: `BlockListUIView` showing its inputs (`RenderedEditorBinding`), read-only.
struct MarkdownEditorView: UIViewRepresentable {
    let inputs: RenderedEditorInputs

    init(_ inputs: RenderedEditorInputs) {
        var inputs = inputs
        inputs.isEditable = false
        self.inputs = inputs
    }

    func makeUIView(context: Context) -> BlockListUIView {
        let view = BlockListUIView(theme: inputs.theme)
        context.coordinator.make(view.engine, showing: inputs)
        return view
    }

    func updateUIView(_ view: BlockListUIView, context: Context) {
        context.coordinator.update(view.engine, showing: inputs)
    }

    static func dismantleUIView(_ view: BlockListUIView, coordinator: RenderedEditorBinding) {
        coordinator.dismantle(view.engine)
    }

    func makeCoordinator() -> RenderedEditorBinding {
        RenderedEditorBinding(controller: inputs.controller)
    }
}
