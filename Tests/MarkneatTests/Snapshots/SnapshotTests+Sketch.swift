import AppKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat

/// The sketch sheet, empty: a stroke drawn here would trap later runs (`SketchTests`).
extension SnapshotTests {
    @Test
    @MainActor
    func sketchSheet() throws {
        for (colorScheme, appearance) in [(ColorScheme.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            let model = SketchCanvasModel(editing: nil, width: 480, appearance: try #require(NSAppearance(named: appearance)))
            assertMacSnapshot(
                SketchSheet(model: model) { _ in },
                size: CGSize(width: 760, height: 340),
                named: colorScheme == .dark ? "dark" : "light",
                colorScheme: colorScheme
            )
        }
    }
}
