import MarkneatEditorCore
import MarkneatKit
import UIKit

/// The rendered document on iOS: a scroller over `BlockListCanvasUIView`, hosting `BlockListEngine`, which decides what
/// mounts where.
final class BlockListUIView: UIScrollView {
    let engine: BlockListEngine
    let canvas = BlockListCanvasUIView()
    let pool = BlockViewPool<TextBlockUIView>()
    var controller: EditorController? {
        engine.controller
    }

    init(theme: EditorTheme) {
        engine = BlockListEngine(theme: theme)
        super.init(frame: .zero)
        engine.host = self
        canvas.list = self
        addSubview(canvas)
        backgroundColor = .systemBackground
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        NotificationCenter.default.addObserver(self, selector: #selector(imageDidLoad(_:)), name: ImageStore.didLoad, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidBecomeActive(_:)), name: UIApplication.didBecomeActiveNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// UIKit lays the scroller out at each step of a scroll, as at a new size.
    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.follow(bounds)
        engine.tileBlocks()
        for block in engine.mounted.values {
            block.view.textBlock.followViewport()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            return
        }
        controller?.applyPendingFocus()
        controller?.applyPendingCaret()
    }

    @objc private func imageDidLoad(_ notification: Notification) {
        if let key = notification.userInfo?[ImageStore.keyInfo] as? String {
            engine.imageDidLoad(key: key)
        }
    }

    @objc private func applicationDidBecomeActive(_ notification: Notification) {
        engine.checkImagesAfresh()
    }
}

/// The list's content: it holds the mounted block views, over their container chrome (quote bars and list markers), so
/// a quote's bar runs unbroken through the gaps between its blocks. The canvas is as tall as the document, too tall for
/// a bitmap of its own: the chrome is drawn by a view over only what shows and around it.
final class BlockListCanvasUIView: UIView {
    weak var list: BlockListUIView? {
        didSet {
            chromeView.list = list
        }
    }
    var chrome: [BlockChrome] {
        get { chromeView.chrome }
        set { chromeView.chrome = newValue }
    }
    private let chromeView = ChromeView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(chromeView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// Keeps the chrome over `viewport` and as much again around it, behind every block, drawn afresh only once the
    /// viewport goes past that.
    func follow(_ viewport: CGRect) {
        if !chromeView.frame.contains(viewport) {
            chromeView.frame = viewport.insetBy(dx: 0, dy: -viewport.height / 2)
            chromeView.setNeedsDisplay()
        }
        if subviews.first !== chromeView {
            sendSubviewToBack(chromeView)
        }
    }
}

private final class ChromeView: UIView {
    weak var list: BlockListUIView?
    var chrome: [BlockChrome] = [] {
        didSet {
            if chrome != oldValue {
                setNeedsDisplay()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// In the canvas's coordinates, as the chrome is placed.
    override func draw(_ rect: CGRect) {
        guard let theme = list?.engine.theme, let context = UIGraphicsGetCurrentContext() else {
            return
        }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        CanvasPainter.draw(chrome, in: rect.offsetBy(dx: frame.minX, dy: frame.minY), markerFont: theme.bodyFont, accent: theme.accent)
    }
}
