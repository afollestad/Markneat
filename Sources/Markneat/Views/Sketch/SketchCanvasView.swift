import AppKit
import MarkneatUI
import Observation
import PencilKit

/// Draws a sketch's strokes from the pointer, with pressure from a tablet, a Sidecar Apple Pencil, or a Force Touch
/// trackpad, and drags its height from the handle below it. AppKit has no `PKCanvasView`.
final class SketchCanvasView: NSView {
    static let inset: CGFloat = 16
    static let handleHeight: CGFloat = 20

    private let model: SketchCanvasModel
    /// The model's sketch as last drawn, in literal colors, at its revision and the scale given.
    private var rendered: (revision: Int, image: CGImage?)?
    private var renderedScale: CGFloat = 0
    private var stroke: SketchStrokeBuilder?
    /// The stroke under way, drawn over `rendered` until it's added.
    private var strokeImage: (image: CGImage, rect: CGRect)?
    private var lastErased: CGPoint?
    /// The height the handle's drag began at, and where.
    private var resizing: (height: CGFloat, y: CGFloat)?
    /// The trackpad's pressure past its click, which comes in events of its own.
    private var trackpadPressure: CGFloat?

    init(model: SketchCanvasModel) {
        self.model = model
        super.init(frame: .zero)
        // One stage: a firm press draws wider rather than force-clicking.
        pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryGeneric)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Sketch canvas")
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override var acceptsFirstResponder: Bool { true }

    private var canvasRect: CGRect {
        CGRect(origin: CGPoint(x: Self.inset, y: Self.inset), size: model.sketch.canvasSize)
    }

    private var handleRect: CGRect {
        CGRect(x: canvasRect.minX, y: canvasRect.maxY, width: canvasRect.width, height: Self.handleHeight)
    }

    private func follow() {
        withObservationTracking {
            _ = model.sketch
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.sketchChanged()
                self?.follow()
            }
        }
        sketchChanged()
    }

    private func sketchChanged() {
        let size = CGSize(width: canvasRect.maxX + Self.inset, height: handleRect.maxY + Self.inset / 2)
        if frame.size != size {
            setFrameSize(size)
        }
        needsDisplay = true
    }

    override func resetCursorRects() {
        addCursorRect(handleRect, cursor: .frameResize(position: .bottom, directions: .all))
        addCursorRect(canvasRect, cursor: .crosshair)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let canvas = canvasRect
        NSColor.textBackgroundColor.setFill()
        canvas.fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: canvas.insetBy(dx: -0.5, dy: -0.5)).stroke()
        if let image = image(of: model.sketch) {
            draw(image, in: canvas)
        }
        if let strokeImage {
            draw(strokeImage.image, in: strokeImage.rect.offsetBy(dx: canvas.minX, dy: canvas.minY))
        }
        let grip = CGRect(x: handleRect.midX - 18, y: handleRect.midY - 2.5, width: 36, height: 5)
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: grip, xRadius: 2.5, yRadius: 2.5).fill()
    }

    private func image(of sketch: Sketch) -> CGImage? {
        let scale = window?.backingScaleFactor ?? 2
        if let rendered, rendered.revision == model.revision, renderedScale == scale {
            return rendered.image
        }
        let image = sketch.drawing.strokes.isEmpty
            ? nil : PlatformSketches.image(of: sketch.drawing, in: CGRect(origin: .zero, size: sketch.canvasSize), scale: scale)
        rendered = (model.revision, image)
        renderedScale = scale
        return image
    }

    private func draw(_ image: CGImage, in rect: CGRect) {
        NSImage(cgImage: image, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Pointer

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let location = convert(event.locationInWindow, from: nil)
        trackpadPressure = nil
        model.beginChange()
        if handleRect.contains(location) {
            resizing = (model.sketch.canvasSize.height, location.y)
            return
        }
        let point = canvasPoint(location)
        guard let ink = model.ink else {
            lastErased = point
            erase(to: point)
            return
        }
        stroke = SketchStrokeBuilder(ink: ink.ink, width: ink.width, start: event.timestamp)
        extendStroke(to: point, with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        let location = convert(event.locationInWindow, from: nil)
        if let resizing {
            model.change { $0.resize(toHeight: resizing.height + location.y - resizing.y) }
        } else if lastErased != nil {
            erase(to: canvasPoint(location))
        } else if stroke != nil {
            extendStroke(to: canvasPoint(location), with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let drawn = stroke?.stroke {
            model.change { $0.drawing.strokes.append(drawn) }
        }
        stroke = nil
        strokeImage = nil
        lastErased = nil
        resizing = nil
        model.endChange()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func pressureChange(with event: NSEvent) {
        trackpadPressure = CGFloat(event.pressure)
    }

    private func canvasPoint(_ location: CGPoint) -> CGPoint {
        CGPoint(x: location.x - canvasRect.minX, y: location.y - canvasRect.minY)
    }

    private func extendStroke(to point: CGPoint, with event: NSEvent) {
        let pressure: SketchPressure = if event.subtype == .tabletPoint {
            .tablet(CGFloat(event.pressure))
        } else if let trackpadPressure {
            .trackpad(trackpadPressure)
        } else {
            .none
        }
        stroke?.add(point, at: event.timestamp, pressure: pressure)
        guard let drawn = stroke?.stroke else {
            return
        }
        if drawn.renderBounds.maxY > model.sketch.canvasSize.height - Sketch.growthZone {
            model.change { $0.grow(reaching: drawn.renderBounds.maxY) }
        }
        let bounds = drawn.renderBounds.intersection(CGRect(origin: .zero, size: model.sketch.canvasSize))
        let scale = window?.backingScaleFactor ?? 2
        strokeImage = bounds.isEmpty ? nil : PlatformSketches.image(of: PKDrawing(strokes: [drawn]), in: bounds, scale: scale)
            .map { ($0, bounds) }
        needsDisplay = true
    }

    private func erase(to point: CGPoint) {
        guard let start = lastErased else {
            return
        }
        model.change { $0.drawing = $0.drawing.erasing(from: start, to: point, width: SketchCanvasModel.eraserWidth) }
        lastErased = point
    }
}
