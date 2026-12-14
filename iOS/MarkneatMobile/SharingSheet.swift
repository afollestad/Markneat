import MarkneatUI
import UIKit

/// The system's share sheet over a note, with the app's extras as actions of its own.
enum SharingSheet {
    static func make(
        _ item: NSItemProvider,
        extras: [SharingExtra],
        in window: UIWindow,
        anchor: SharingAnchor?,
        chose: @escaping (SharingExtra) -> Void
    ) -> UIActivityViewController {
        let (activities, completion) = offering(extras, chose: chose)
        let configuration = UIActivityItemsConfiguration(itemProviders: [item])
        configuration.applicationActivitiesProvider = { activities }
        let sheet = UIActivityViewController(activityItemsConfiguration: configuration)
        sheet.completionWithItemsHandler = completion
        if let popover = sheet.popoverPresentationController {
            if let view = anchor?.view, let rect = anchor?.rect {
                popover.sourceView = view
                popover.sourceRect = rect
            } else {
                let trailing = TrailingAnchor(window)
                (popover.sourceView, popover.sourceRect) = trailing.place()
                popover.delegate = trailing
                // The popover holds its delegate weakly.
                sheet.completionWithItemsHandler = { type, done, items, error in
                    withExtendedLifetime(trailing) { completion(type, done, items, error) }
                }
            }
        }
        return sheet
    }

    /// The sheet's actions for `extras`, and its completion, which tells `chose` the one picked once the sheet is gone: what
    /// an extra shows, as an alert, can't show over it.
    static func offering(
        _ extras: [SharingExtra], chose: @escaping (SharingExtra) -> Void
    ) -> ([ExtraActivity], UIActivityViewController.CompletionWithItemsHandler) {
        // Exports read as cancelled until `MobileSystem.chooseExportDestination` hands one to the exporting picker.
        let offered = extras.filter(\.isOfferedOnIOS)
        let activities = offered.map { ExtraActivity(title: $0.title, symbol: $0.symbol) }
        return (activities, { _, _, _, _ in
            if let picked = activities.firstIndex(where: \.wasPicked) {
                chose(offered[picked])
            }
        })
    }
}

/// Points the sheet's popover at the end of the window's trailing navigation bar, again as the window's bars resize, as on
/// rotation: SwiftUI hands a toolbar button's action no view, and Share is the bar's last item.
private final class TrailingAnchor: NSObject, UIPopoverPresentationControllerDelegate {
    private weak var window: UIWindow?

    init(_ window: UIWindow) {
        self.window = window
    }

    func place() -> (UIView?, CGRect) {
        guard let window else {
            return (nil, .zero)
        }
        guard let bar = Self.trailingNavigationBar(in: window) else {
            return (window, CGRect(x: window.bounds.maxX - 52, y: window.safeAreaInsets.top, width: 44, height: 1))
        }
        return (bar, CGRect(x: bar.bounds.maxX - 52, y: 0, width: 44, height: bar.bounds.height))
    }

    func popoverPresentationController(
        _ popoverPresentationController: UIPopoverPresentationController,
        willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>,
        in view: AutoreleasingUnsafeMutablePointer<UIView>
    ) {
        let (anchor, anchorRect) = place()
        if let anchor {
            view.pointee = anchor
            rect.pointee = anchorRect
        }
    }

    /// The shown navigation bar furthest right: the editor's, or the inspector's beside it.
    private static func trailingNavigationBar(in window: UIWindow) -> UINavigationBar? {
        var bars: [UINavigationBar] = []
        var views: [UIView] = [window]
        while let view = views.popLast() {
            if let bar = view as? UINavigationBar, !bar.isHidden, bar.alpha > 0 {
                bars.append(bar)
            } else {
                views.append(contentsOf: view.subviews)
            }
        }
        return bars.max { $0.convert($0.bounds, to: window).maxX < $1.convert($1.bounds, to: window).maxX }
    }
}

/// An extra in the sheet's actions, which tells the sheet's completion it was picked.
nonisolated final class ExtraActivity: UIActivity {
    private let title: String
    private let symbol: String
    private(set) var wasPicked = false

    init(title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
        super.init()
    }

    override static var activityCategory: UIActivity.Category {
        .action
    }

    override var activityType: UIActivity.ActivityType? {
        UIActivity.ActivityType("com.afollestad.markneat.\(symbol)")
    }

    override var activityTitle: String? {
        title
    }

    override var activityImage: UIImage? {
        UIImage(systemName: symbol)
    }

    override func canPerform(withActivityItems activityItems: [Any]) -> Bool {
        true
    }

    override func perform() {
        wasPicked = true
        activityDidFinish(true)
    }
}

private extension SharingExtra {
    var isOfferedOnIOS: Bool {
        if case .unavailable = self {
            return true
        }
        return false
    }
}
