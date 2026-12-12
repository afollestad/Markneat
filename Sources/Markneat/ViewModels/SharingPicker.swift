import AppKit
import MarkneatUI

extension SharingAnchor {
    /// What `event` clicked, read as it's handled, before the pointer moves on; `nil` for a press without the pointer,
    /// as from VoiceOver.
    static func clicked(by event: NSEvent?) -> SharingAnchor? {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown, let frame = event.window?.contentView?.superview else {
            return nil
        }
        let point = frame.convert(event.locationInWindow, from: nil)
        // A toolbar item's own view, not the bar or a hosting view across it.
        if let hit = frame.hitTest(point), hit.bounds.width < 80 {
            return SharingAnchor(view: hit, rect: hit.bounds)
        }
        return SharingAnchor(view: frame, rect: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2))
    }
}

/// The system's share sheet. It keeps itself until the sheet closes, as the picker holds its delegate weakly.
final class SharingPicker: NSObject, NSSharingServicePickerDelegate {
    private let extras: [SharingExtra]
    private let chose: (SharingExtra) -> Void
    private var keptAlive: SharingPicker?

    private init(extras: [SharingExtra], chose: @escaping (SharingExtra) -> Void) {
        self.extras = extras
        self.chose = chose
    }

    static func show(
        _ item: NSItemProvider,
        extras: [SharingExtra],
        in window: NSWindow?,
        anchor: SharingAnchor?,
        chose: @escaping (SharingExtra) -> Void
    ) {
        guard let window, let frame = window.contentView?.superview else {
            return
        }
        let presenter = SharingPicker(extras: extras, chose: chose)
        presenter.keptAlive = presenter
        let picker = NSSharingServicePicker(items: [item])
        picker.delegate = presenter
        if let anchor, let view = anchor.view, view.window === window {
            picker.show(relativeTo: anchor.rect, of: view, preferredEdge: .minY)
        } else {
            // Below the toolbar's trailing end, where Share is, in the frame view: the content view is flipped, and
            // runs under the toolbar.
            let below = window.contentLayoutRect
            picker.show(relativeTo: NSRect(x: below.maxX - 80, y: below.maxY - 1, width: 2, height: 1), of: frame, preferredEdge: .minY)
        }
    }

    func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker,
        sharingServicesForItems items: [Any],
        proposedSharingServices proposedServices: [NSSharingService]
    ) -> [NSSharingService] {
        proposedServices + extras.map { extra in
            let image = NSImage(systemSymbolName: extra.symbol, accessibilityDescription: nil) ?? NSImage()
            return NSSharingService(title: extra.title, image: image, alternateImage: nil) { [chose] in
                chose(extra)
            }
        }
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        keptAlive = nil
    }
}
