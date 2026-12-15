import MarkneatSnapshotSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit

/// Renders `view` as this simulator's screen shows it, safe area included, at the default text size, and compares it
/// against the baseline for this kind of device: `scripts/ios/test.sh` runs every test on one iPhone and one iPad.
func assertMobileSnapshot<V: View>(
    _ view: @autoclosure () -> V,
    named: String? = nil,
    colorScheme: ColorScheme = .light,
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
            traits.preferredContentSizeCategory = .large
            traits.legibilityWeight = .regular
            traits.accessibilityContrast = .normal
        }
    )
    // Drawn in the key window, since an offscreen render leaves out the glass bars and their contents. A tenth of the
    // shared pixel allowance: a full screen's 1% let a changed sentence pass.
    assertSnapshot(
        of: UIHostingController(rootView: view().snapshotEnvironment(colorScheme).appAccent(SnapshotAccent.color)),
        as: .image(on: config, drawHierarchyInKeyWindow: true, precision: 0.999, perceptualPrecision: defaultPerceptualPrecision),
        named: [device, named].compactMap(\.self).joined(separator: "-"),
        record: snapshotRecordMode,
        fileID: fileID,
        file: filePath,
        testName: testName,
        line: line,
        column: column
    )
}
