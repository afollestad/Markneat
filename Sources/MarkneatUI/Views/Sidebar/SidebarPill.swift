import SwiftUI

/// The pill under a file's glyph or a folder's toggle.
package struct SidebarPill<Content: View>: View {
    let tint: Color
    var fillOpacity = 0.16
    @ViewBuilder let content: Content

    package init(tint: Color, fillOpacity: Double = 0.16, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.fillOpacity = fillOpacity
        self.content = content()
    }

    package var body: some View {
        content
            .frame(width: SidebarRowMetrics.pillWidth, height: 16)
            .background(
                RoundedRectangle(cornerRadius: AppMetrics.badgeCornerRadius, style: .continuous)
                    .fill(BadgeTint(color: tint).opacity(fillOpacity))
            )
    }
}

/// Sizes every sidebar row lines up on.
package enum SidebarRowMetrics {
    /// Every pill is this wide, so the names beside them line up.
    package static let pillWidth: CGFloat = 20
    /// Between a row's pill and its name.
    package static let pillSpacing: CGFloat = 8
    package static let trailingGap: CGFloat = 4
    static let indentPerLevel: CGFloat = 20

    package static func indent(atDepth depth: Int) -> CGFloat {
        CGFloat(depth) * indentPerLevel
    }
}
