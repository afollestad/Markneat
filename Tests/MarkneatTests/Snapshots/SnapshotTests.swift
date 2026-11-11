import MarkneatKit
import SwiftUI
import Testing

@testable import Markneat

/// Every image snapshot, app and editor alike. Companion files (`SnapshotTests+<Topic>.swift`) extend this suite, so
/// its serialization covers them: snapshots host real windows, which must never render concurrently.
@Suite(.serialized)
struct SnapshotTests {
    /// Records a `light` and a `dark` baseline of `view`.
    func assertBothAppearances<V: View>(
        _ view: @autoclosure () -> V,
        size: CGSize,
        fileID: StaticString = #fileID,
        filePath: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line,
        column: UInt = #column
    ) {
        for colorScheme in [ColorScheme.light, .dark] {
            assertMacSnapshot(
                view(),
                size: size,
                named: colorScheme == .dark ? "dark" : "light",
                colorScheme: colorScheme,
                fileID: fileID,
                filePath: filePath,
                testName: testName,
                line: line,
                column: column
            )
        }
    }

    @Test
    func placeholderWindow() {
        assertBothAppearances(WorkspaceWindow(workspace: .internal(.notes)), size: CGSize(width: 640, height: 420))
    }
}
