import SwiftUI

extension View {
    /// A tooltip that only repeats the view's label or value, kept from VoiceOver: `help(_:)` is also the view's hint, so
    /// it would be read twice. Clears the hints of the views inside too. In a Mac toolbar or segmented control, AppKit
    /// speaks the tooltip regardless.
    package func tooltipOnly(_ text: String) -> some View {
        help(Text(verbatim: text)).accessibilityHint(Text(verbatim: ""))
    }
}
