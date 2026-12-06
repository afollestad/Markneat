import MarkneatKit
import SwiftUI

/// A Markdown file's one-line summary under its name, dimmer than the name.
struct SidebarRowSummary: View {
    let summary: FileSummary
    @Environment(\.sidebarRowSize) private var rowSize

    var body: some View {
        switch summary.state {
        case .pending:
            Text(verbatim: " ")
                .font(font)
                .accessibilityHidden(true)
        case .empty:
            EmptyView()
        case .text(let text):
            Text(verbatim: text)
                .font(font)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.trailing, SidebarNodeRow.trailingGap)
        }
    }

    /// One size below the name's, which System Settings ▸ Appearance ▸ Sidebar icon size scales.
    private var font: Font {
        switch rowSize {
        case .small:
            .caption
        case .large:
            .body
        default:
            .subheadline
        }
    }
}
