import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat

/// Every image snapshot, app and editor alike. Companion files (`SnapshotTests+<Topic>.swift`) extend this suite, so
/// its serialization covers them: snapshots host real windows, which must never render concurrently.
@Suite(.serialized, .timeLimit(.minutes(1)))
struct SnapshotTests {
    /// AppKit can post an event of its own under a hosted window, which would end the test process (`MainRunLoop`).
    init() async {
        await MainRunLoop.keepRunning(for: Test.current?.name)
    }

    /// Records a `light` and a `dark` baseline of `view`.
    func assertBothAppearances<V: View>(
        _ view: @autoclosure () -> V,
        size: CGSize,
        fieldFont: Font = .body,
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
                fieldFont: fieldFont,
                fileID: fileID,
                filePath: filePath,
                testName: testName,
                line: line,
                column: column
            )
        }
    }
}
