import AppKit
import SwiftUI
import Testing

extension SnapshotTests {
    @Test(arguments: [-4.0, 4.0])
    func captureRemeasuresAFieldWhoseIntrinsicHeightChanged(_ difference: CGFloat) throws {
        let field = ResizingField()
        field.offset = difference
        let content = FieldHost(field: field).frame(width: 300, height: 100, alignment: .top)
        let controller = NSHostingController(rootView: AnyView(content))
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 300, height: 100), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { closeSnapshotWindow(window, controller: controller) }
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try #require(field.frame.height == field.intrinsicContentSize.height)

        field.offset = 0
        settleSnapshotWindow(window, controller: controller)
        #expect(field.frame.height == field.intrinsicContentSize.height)
    }
}

private struct FieldHost: NSViewRepresentable {
    let field: ResizingField

    func makeNSView(context: Context) -> ResizingField { field }
    func updateNSView(_ field: ResizingField, context: Context) {}
}

private final class ResizingField: NSTextField {
    var offset: CGFloat = 0

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.height += offset
        return size
    }
}
