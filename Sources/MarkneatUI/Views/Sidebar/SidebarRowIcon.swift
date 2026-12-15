import SwiftUI

/// A row's symbol at the row's text size, in a column of one width so the names beside it line up.
package struct SidebarRowIcon: View {
    let systemName: String
    let tint: Color
    var scale = Image.Scale.medium

    @ScaledMetric(relativeTo: .body) private var width = SidebarRowMetrics.iconWidth

    package init(_ systemName: String, tint: Color, scale: Image.Scale = .medium) {
        self.systemName = systemName
        self.tint = tint
        self.scale = scale
    }

    package var body: some View {
        Image(systemName: systemName)
            .imageScale(scale)
            .foregroundStyle(BadgeTint(color: tint))
            .frame(width: width)
    }
}

/// Sizes every sidebar row lines up on.
package enum SidebarRowMetrics {
    /// Every icon's column is this wide before Dynamic Type scales it, so the names beside them line up.
    package static let iconWidth = PlatformMetrics.sidebarIconWidth
    /// Between a row's icon and its name.
    package static let iconSpacing: CGFloat = 5
    package static let trailingGap: CGFloat = 4

    /// A level indents by one icon column, so a child's icon starts where its parent's ends.
    package static func indent(atDepth depth: Int) -> CGFloat {
        CGFloat(depth) * iconWidth
    }
}

extension View {
    /// Indents a row by ``SidebarRowMetrics/indent(atDepth:)``, scaled with the icon column for Dynamic Type.
    package func sidebarIndent(atDepth depth: Int) -> some View {
        modifier(SidebarIndent(depth: depth))
    }
}

private struct SidebarIndent: ViewModifier {
    let depth: Int
    @ScaledMetric(relativeTo: .body) private var iconWidth = SidebarRowMetrics.iconWidth

    func body(content: Content) -> some View {
        content.padding(.leading, CGFloat(depth) * iconWidth)
    }
}
