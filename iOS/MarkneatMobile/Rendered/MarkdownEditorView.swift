import MarkneatEditorCore
import SwiftUI

/// The rendered document in SwiftUI: `BlockListUIView` showing its inputs (`RenderedEditorBinding`).
struct MarkdownEditorView: UIViewRepresentable {
    let inputs: RenderedEditorInputs
    var makeKeyboardBar: (() -> UIView)?

    init(_ inputs: RenderedEditorInputs, makeKeyboardBar: (() -> UIView)? = nil) {
        self.inputs = inputs
        self.makeKeyboardBar = makeKeyboardBar
    }

    func makeUIView(context: Context) -> BlockListUIView {
        let view = BlockListUIView(theme: inputs.theme)
        view.canvas.keyboardBar = makeKeyboardBar?()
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
