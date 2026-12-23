import AppKit
import MarkneatUI
import SwiftUI

/// The canvas a sketch is drawn on, with its tools above it.
struct SketchSheet: View {
    @Bindable var model: SketchCanvasModel
    /// Ends the sheet, keeping what was drawn when `true`.
    let finish: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            SketchToolbar(model: model, finish: finish)
            Divider()
            SketchCanvasScroller(model: model)
        }
    }
}

private struct SketchToolbar: View {
    @Bindable var model: SketchCanvasModel
    let finish: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button("Cancel") { finish(false) }
                .keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            Picker("Tool", selection: $model.tool) {
                ForEach(SketchCanvasModel.Tool.allCases, id: \.self) { tool in
                    // A segment reads its image's description, not `accessibilityLabel`.
                    Image(nsImage: NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title) ?? NSImage())
                        .help(tool.title)
                        .tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            SketchColors(model: model)
            Slider(value: $model.thickness, in: 0...1) {
                Text("Width")
            }
            .labelsHidden()
            .frame(width: 80)
            .disabled(model.tool == .eraser)
            .tooltipOnly("Width")
            .accessibilityLabel("Width")
            ControlGroup {
                Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
                    .disabled(!model.canUndo)
                    .help("Undo")
                Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                    .disabled(!model.canRedo)
                    .help("Redo")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            Spacer(minLength: 0)
            Button("Done") { finish(true) }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canFinish)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct SketchColors: View {
    private static let swatches: [(name: String, color: NSColor)] = [
        ("Black", NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)),
        ("White", NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)),
        ("Gray", NSColor(srgbRed: 0.56, green: 0.56, blue: 0.58, alpha: 1)),
        ("Red", NSColor(srgbRed: 0.9, green: 0.22, blue: 0.21, alpha: 1)),
        ("Orange", NSColor(srgbRed: 0.96, green: 0.56, blue: 0.13, alpha: 1)),
        ("Green", NSColor(srgbRed: 0.2, green: 0.68, blue: 0.33, alpha: 1)),
        ("Blue", NSColor(srgbRed: 0.18, green: 0.45, blue: 0.9, alpha: 1)),
        ("Purple", NSColor(srgbRed: 0.6, green: 0.32, blue: 0.85, alpha: 1))
    ]

    @Bindable var model: SketchCanvasModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.swatches, id: \.name) { swatch in
                Button {
                    model.color = swatch.color
                } label: {
                    Circle()
                        .fill(Color(nsColor: swatch.color))
                        .overlay(Circle().strokeBorder(.separator))
                        .overlay(Circle().strokeBorder(.primary, lineWidth: 2).padding(-3).opacity(isPicked(swatch.color) ? 1 : 0))
                        .frame(width: 16, height: 16)
                        .padding(3)
                }
                .buttonStyle(.plain)
                .tooltipOnly(swatch.name)
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(isPicked(swatch.color) ? .isSelected : [])
            }
            ColorPicker("Color", selection: Binding {
                Color(nsColor: model.color)
            } set: { color in
                model.color = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
            }, supportsOpacity: false)
            .labelsHidden()
            .help("Other Color")
        }
        .disabled(model.tool == .eraser)
    }

    /// Within rounding: a color back from the picker, through `Color`, drifts off a swatch's.
    private func isPicked(_ color: NSColor) -> Bool {
        guard let picked = model.color.usingColorSpace(.sRGB) else {
            return false
        }
        return [
            (picked.redComponent, color.redComponent), (picked.greenComponent, color.greenComponent),
            (picked.blueComponent, color.blueComponent)
        ].allSatisfy { abs($0 - $1) < 0.02 }
    }
}

private struct SketchCanvasScroller: NSViewRepresentable {
    let model: SketchCanvasModel

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        let canvas = SketchCanvasView(model: model)
        scrollView.documentView = canvas
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

/// Keeps a canvas narrower than the sheet in its middle.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        if let document = documentView, document.frame.width < bounds.width {
            bounds.origin.x = (document.frame.width - bounds.width) / 2
        }
        return bounds
    }
}

private extension SketchCanvasModel.Tool {
    var title: String {
        switch self {
        case .pen: "Pen"
        case .pencil: "Pencil"
        case .marker: "Marker"
        case .eraser: "Eraser"
        }
    }

    var symbol: String {
        switch self {
        case .pen: "pencil.tip"
        case .pencil: "pencil"
        case .marker: "highlighter"
        case .eraser: "eraser"
        }
    }
}
