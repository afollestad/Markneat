import SwiftUI

/// The shared sizes surfaces are built from, so a field, a pill, and a banner read as one family.
enum AppMetrics {
    /// Pills, icon tiles, and the rename field's box.
    static let badgeCornerRadius: CGFloat = 4
    /// Banners and other free-standing containers.
    static let containerCornerRadius: CGFloat = 8
    /// The inset inside a pane, such as a sheet's body.
    static let paneInset: CGFloat = 16
}

/// A tint that turns into the selected-row text color on a selected row, where the tint itself would vanish into the
/// accent highlight.
struct BadgeTint: ShapeStyle {
    let color: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.backgroundProminence == .increased ? Color(nsColor: .alternateSelectedControlTextColor) : color
    }
}
