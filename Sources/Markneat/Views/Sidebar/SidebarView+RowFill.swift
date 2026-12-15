import AppKit
import MarkneatUI
import SwiftUI

extension View {
    /// The row pads itself in place of the list's vertical row insets and fills its row, so its guides reach the rows
    /// above and below: the list centers a short row in a taller one, leaving a gap that varies with the row's height.
    /// The drag measures the whole row, so a folder's drop border takes in its guides.
    func sidebarRowFill(_ path: String, depth: Int) -> some View {
        padding(.vertical, SidebarIndentGuides.rowInset)
            .frame(maxHeight: .infinity)
            .background(alignment: .leading) { SidebarIndentGuides(depth: depth) }
            .sidebarDragGeometry(path)
            .listRowInsets(.vertical, 0)
    }
}

/// A faint line down a row for each folder it's inside, under the center of that folder's icon.
private struct SidebarIndentGuides: View {
    /// The list's own vertical row inset, so rows keep their height.
    static let rowInset: CGFloat = 4

    let depth: Int

    var body: some View {
        if depth > 0 {
            Canvas { context, size in
                for level in 0..<depth {
                    let center = SidebarRowMetrics.indent(atDepth: level) + SidebarRowMetrics.iconWidth / 2
                    context.fill(Path(CGRect(x: center - 0.5, y: 0, width: 1, height: size.height)), with: .color(Color(nsColor: .separatorColor)))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
