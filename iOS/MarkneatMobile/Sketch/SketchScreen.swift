import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import PencilKit
import UIKit

/// A sketch drawn full screen: its canvas at its own width, centered, PencilKit's tool picker below, and a handle under
/// the canvas that drags its height.
final class SketchScreen: UIViewController {
    /// A new sketch's height before it grows.
    static let newHeight: CGFloat = 240
    static let inset: CGFloat = 16
    static let handleHeight: CGFloat = 32
    /// How far each VoiceOver swipe on the handle moves the canvas's bottom.
    static let heightStep: CGFloat = 40

    private(set) var sketch: Sketch
    /// Given the sketch on Done if it changed, else `nil`; called once the screen begins to go.
    var finish: ((Sketch?) -> Void)?
    let canvas = SketchCanvas()
    let handle = SketchHeightHandle()
    private let original: Sketch?
    private let file: SketchFile?
    private let scroll = SketchScrollView()
    private let page = UIView()
    private let toolPicker: PKToolPicker
    private var heightDrag: HeightDrag?
    /// The lowest ink since the person last set the height, which only ink past grows the canvas from: the lowest ink
    /// is within reach of a canvas trimmed to it, and an erase's Undo would otherwise grow it again. A height's undo
    /// step carries it, so undoing a trim and then an erase finds it as it was.
    private var inkReach = -CGFloat.infinity
    private var undoObservers: [any NSObjectProtocol] = []
    private lazy var done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.end(done: true) })
    private lazy var undo = barButton("arrow.uturn.backward", "Undo") { $0.canvas.history.undo() }
    private lazy var redo = barButton("arrow.uturn.forward", "Redo") { $0.canvas.history.redo() }

    /// `editing`'s strokes and canvas, read from `file`, or a new canvas `width` wide; the pen draws first in `ink`.
    init(editing: Sketch?, from file: SketchFile? = nil, width: CGFloat, ink: UIColor) {
        original = file?.draft == nil ? editing : nil
        self.file = file
        sketch = editing ?? Sketch(canvasSize: CGSize(width: width, height: Self.newHeight))
        inkReach = sketch.drawing.strokes.isEmpty ? -.infinity : sketch.drawing.bounds.maxY
        // The pen in the appearance's text color, which a dark one's black ink would vanish against.
        toolPicker = PKToolPicker(toolItems: PKToolPicker.defaultToolItems.map { item in
            guard let inking = item as? PKToolPickerInkingItem, inking.inkingTool.inkType == .pen else {
                return item
            }
            return PKToolPickerInkingItem(type: .pen, color: ink, width: inking.inkingTool.width, identifier: inking.identifier)
        })
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    isolated deinit {
        undoObservers.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Sketch"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.end(done: false) })
        // PencilKit's tool picker has no Undo on iOS 26.
        navigationItem.rightBarButtonItems = [done, redo, undo]
        view.backgroundColor = .secondarySystemBackground
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.alwaysBounceVertical = true
        scroll.panGestureRecognizer.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        scroll.delegate = self
        view.addSubview(scroll)
        page.backgroundColor = .systemBackground
        scroll.addSubview(page)
        // In the light appearance, as the PNG is drawn: a dark one lightens dark ink (`PlatformSketches`).
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawingPolicy = .default
        canvas.drawing = sketch.drawing
        canvas.delegate = self
        scroll.addSubview(canvas)
        handle.screen = self
        scroll.addSubview(handle)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(draggedHandle(_:)))
        // At once, before the scroll view's pan can take the finger.
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        handle.addGestureRecognizer(press)
        toolPicker.colorUserInterfaceStyle = .light
        toolPicker.addObserver(canvas)
        toolPicker.addObserver(self)
        undoObservers = [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange, .NSUndoManagerDidCloseUndoGroup]
            .map { name in
                NotificationCenter.default.addObserver(forName: name, object: canvas.history, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshBarItems() }
                }
            }
        refreshBarItems()
    }

    /// Not after it appears: the note's keyboard would stand over the screen as it comes up.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        toolPicker.setVisible(true, forFirstResponder: canvas)
        canvas.becomeFirstResponder()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layOutCanvas()
    }

    private func layOutCanvas() {
        let size = sketch.canvasSize
        let left = max(Self.inset, ((scroll.bounds.width - size.width) / 2).rounded())
        let frame = CGRect(origin: CGPoint(x: left, y: Self.inset), size: size)
        page.frame = frame
        canvas.frame = frame
        placeHandle()
        scroll.contentSize = CGSize(width: frame.maxX + Self.inset, height: frame.maxY + Self.handleHeight + Self.inset)
    }

    /// Under the part of the canvas that shows, so its grip stays in sight under a canvas wider than the screen.
    private func placeHandle() {
        let frame = canvas.frame
        let left = max(frame.minX, scroll.bounds.minX)
        let right = min(frame.maxX, scroll.bounds.maxX)
        handle.frame = CGRect(x: left, y: frame.maxY, width: max(right - left, 0), height: Self.handleHeight)
    }

    /// The canvas's bottom moved to `height`, never above its ink, as one undo step.
    func resize(toHeight height: CGFloat) {
        let before = sketch.canvasSize.height
        sketch.resize(toHeight: height)
        guard sketch.canvasSize.height != before else {
            return
        }
        registerHeightUndo(back: before, reach: inkReach)
        reachInk()
        layOutCanvas()
    }

    private func reachInk() {
        inkReach = sketch.drawing.strokes.isEmpty ? -.infinity : sketch.drawing.bounds.maxY
    }

    private func registerHeightUndo(back height: CGFloat, reach: CGFloat) {
        canvas.history.registerUndo(withTarget: self) { screen in
            let now = (screen.sketch.canvasSize.height, screen.inkReach)
            screen.sketch.canvasSize.height = height
            screen.inkReach = reach
            screen.layOutCanvas()
            screen.registerHeightUndo(back: now.0, reach: now.1)
        }
        canvas.history.setActionName("Resize Canvas")
    }

    @objc private func draggedHandle(_ press: UILongPressGestureRecognizer) {
        let finger = press.location(in: scroll).y
        switch press.state {
        case .began:
            beginHeightDrag(at: finger)
        case .changed:
            moveHeightDrag(to: finger)
        default:
            endHeightDrag()
        }
    }

    /// A finger on the handle at `finger`, down the scroll view.
    func beginHeightDrag(at finger: CGFloat) {
        heightDrag = HeightDrag(height: sketch.canvasSize.height, finger: finger, reach: inkReach)
    }

    func moveHeightDrag(to finger: CGFloat) {
        guard let drag = heightDrag else {
            return
        }
        sketch.resize(toHeight: drag.height + finger - drag.finger)
        if sketch.canvasSize.height == drag.height {
            inkReach = drag.reach
        } else {
            reachInk()
        }
        layOutCanvas()
    }

    /// The drag's change, as one undo step.
    func endHeightDrag() {
        guard let drag = heightDrag else {
            return
        }
        heightDrag = nil
        if sketch.canvasSize.height != drag.height {
            registerHeightUndo(back: drag.height, reach: drag.reach)
        }
    }

    private func refreshBarItems() {
        done.isEnabled = !sketch.drawing.strokes.isEmpty
        undo.isEnabled = canvas.history.canUndo
        redo.isEnabled = canvas.history.canRedo
    }

    private func barButton(_ symbol: String, _ label: String, _ action: @escaping (SketchScreen) -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { [weak self] _ in self.map(action) })
        item.accessibilityLabel = label
        return item
    }

    /// What Done would give now.
    private var changed: Sketch? {
        !sketch.drawing.strokes.isEmpty && sketch != original ? sketch : nil
    }

    /// `WindowSystem.openSketch(in:)`.
    var unfinished: SketchFile? {
        guard finish != nil, file?.isLocked != true, let changed, let png = changed.png() else {
            return nil
        }
        var kept = SketchFile(png: png, size: changed.canvasSize)
        kept.source = file?.source
        return kept
    }

    func end(done: Bool, animated: Bool = true) {
        guard let finish else {
            return
        }
        self.finish = nil
        toolPicker.setVisible(false, forFirstResponder: canvas)
        // Begun before the answer goes, so its caller waits the dismissal out.
        // By what presented it: dismissing itself takes down only what stands over it.
        (presentingViewController ?? self).dismiss(animated: animated)
        finish(done ? changed : nil)
    }
}

extension SketchScreen: PKCanvasViewDelegate {
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        sketch.drawing = canvasView.drawing
        // An empty drawing's bounds are infinite.
        let bottom = sketch.drawing.bounds.maxY
        if !sketch.drawing.strokes.isEmpty, bottom > inkReach {
            inkReach = bottom
            let height = sketch.canvasSize.height
            sketch.grow(reaching: bottom)
            if sketch.canvasSize.height != height {
                layOutCanvas()
            }
        }
        refreshBarItems()
    }
}

extension SketchScreen: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        placeHandle()
    }
}

extension SketchScreen: PKToolPickerObserver {
    func toolPickerFramesObscuredDidChange(_ toolPicker: PKToolPicker) {
        let obscured = toolPicker.frameObscured(in: view)
        scroll.contentInset.bottom = obscured.isNull ? 0 : max(view.bounds.maxY - obscured.minY - view.safeAreaInsets.bottom, 0)
        scroll.verticalScrollIndicatorInsets.bottom = scroll.contentInset.bottom
    }
}

/// Scrolls as PencilKit's own canvas does: a pencil never, and a finger that draws only with two.
private final class SketchScrollView: UIScrollView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // At each touch: the tool picker's Draw with Finger changes it while the screen shows.
        panGestureRecognizer.minimumNumberOfTouches = UIPencilInteraction.prefersPencilOnlyDrawing ? 1 : 2
        return super.hitTest(point, with: event)
    }
}

/// The canvas, with an undo of its own: the responder chain's is the window's, which the note's edits are undone with.
final class SketchCanvas: PKCanvasView {
    let history = UndoManager()

    override var undoManager: UndoManager? {
        history
    }
}

/// The grip under the canvas, which drags its bottom.
final class SketchHeightHandle: UIView {
    weak var screen: SketchScreen?
    private let grip = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        grip.backgroundColor = .tertiaryLabel
        grip.layer.cornerRadius = 2.5
        addSubview(grip)
        isAccessibilityElement = true
        accessibilityLabel = "Canvas Height"
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        grip.frame = CGRect(x: bounds.midX - 18, y: bounds.midY - 2.5, width: 36, height: 5)
    }

    override var accessibilityValue: String? {
        get { screen.map { "\(Int($0.sketch.canvasSize.height)) points" } }
        set {}
    }

    override func accessibilityIncrement() {
        screen.map { $0.resize(toHeight: $0.sketch.canvasSize.height + SketchScreen.heightStep) }
    }

    override func accessibilityDecrement() {
        screen.map { $0.resize(toHeight: $0.sketch.canvasSize.height - SketchScreen.heightStep) }
    }
}

/// Where a drag of the handle started: the canvas's height and `inkReach` then, and the finger down the scroll view.
private struct HeightDrag {
    let height: CGFloat
    let finger: CGFloat
    let reach: CGFloat
}
