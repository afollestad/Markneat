import MarkneatSnapshotSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit

/// Renders `view` as this simulator's screen shows it, safe area included, at `contentSize` whatever its own text size, and
/// compares it against the baseline for this kind of device: `scripts/ios/test.sh` runs every test on one iPhone and one iPad.
func assertMobileSnapshot<V: View>(
    _ view: @autoclosure () -> V,
    named: String? = nil,
    colorScheme: ColorScheme = .light,
    contentSize: UIContentSizeCategory = .large,
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) throws {
    let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
    let window = try #require(
        windows.first,
        "The host app shows no window to measure",
        sourceLocation: sourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
    )
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    try #require(
        window.bounds.height > window.bounds.width,
        "The baselines are portrait; rotate the simulator back",
        sourceLocation: sourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
    )
    let config = ViewImageConfig(
        safeArea: window.safeAreaInsets,
        size: window.bounds.size,
        traits: UITraitCollection { traits in
            traits.userInterfaceStyle = colorScheme == .dark ? .dark : .light
            traits.preferredContentSizeCategory = contentSize
            traits.legibilityWeight = .regular
            traits.accessibilityContrast = .normal
        }
    )
    // Drawn in the key window, since an offscreen render leaves out the glass bars and their contents. A tenth of the
    // shared pixel allowance: a full screen's 1% let a changed sentence pass.
    let rendered = Snapshotting<UIViewController, UIImage>.image(
        on: config,
        drawHierarchyInKeyWindow: true,
        precision: 0.999,
        perceptualPrecision: defaultPerceptualPrecision
    )
    // Compared as its PNG stores it: the render is extended sRGB and the PNG Display P3, and SnapshotTesting's perceptual
    // comparison skips color management, so any near miss counts every saturated pixel as a miss.
    let stored = Snapshotting<UIViewController, UIImage>(pathExtension: rendered.pathExtension, diffing: rendered.diffing) { controller in
        rendered.snapshot(controller).map { image in
            image.pngData().flatMap { UIImage(data: $0, scale: image.scale) } ?? image
        }
    }
    assertSnapshot(
        of: UIHostingController(rootView: view().snapshotEnvironment(colorScheme).appAccent(SnapshotAccent.color)),
        as: stored,
        named: [device, named].compactMap(\.self).joined(separator: "-"),
        record: snapshotRecordMode,
        fileID: fileID,
        file: filePath,
        testName: testName,
        line: line,
        column: column
    )
}
