import MarkneatKit
import SwiftUI

/// A Markdown file's one-line summary under its name, dimmer than the name.
package struct SidebarRowSummary: View {
    let summary: FileSummary
    @Environment(\.sidebarRowSize) private var rowSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sidebarSummaryPulses) private var pulses

    package init(summary: FileSummary) {
        self.summary = summary
    }

    package var body: some View {
        switch summary.state {
        case .pending:
            Text(verbatim: " ")
                .font(Self.font(for: rowSize))
                .accessibilityHidden(true)
        case .loading:
            SummarySkeleton(font: Self.font(for: rowSize), pulses: pulses && !reduceMotion)
        case .empty:
            EmptyView()
        case .text(let text):
            Text(verbatim: text)
                .font(Self.font(for: rowSize))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.trailing, SidebarRowMetrics.trailingGap)
        }
    }

    /// One size below the name's, which System Settings ▸ Appearance ▸ Sidebar icon size scales.
    static func font(for rowSize: SidebarRowSize) -> Font {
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

extension EnvironmentValues {
    /// Whether a loading summary's placeholder pulses; snapshots turn it off to capture one frame.
    @Entry var sidebarSummaryPulses = true
}

/// A summary the model is still writing: a faint bar a line of `font` tall.
private struct SummarySkeleton: View {
    let font: Font
    let pulses: Bool

    var body: some View {
        // The hidden text sizes the bar as a line of the summary would be, at every sidebar size.
        Text(verbatim: " ")
            .font(font)
            .frame(maxWidth: 120, alignment: .leading)
            .hidden()
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .fill(.quaternary)
                    .padding(.vertical, 2)
                    // Phases rather than a repeating animation of a state, which a row hosted again finds already set.
                    .phaseAnimator(pulses ? [1, 0.4] : [1]) { bar, opacity in
                        bar.opacity(opacity)
                    } animation: { _ in
                        .easeInOut(duration: 0.9)
                    }
            }
            .accessibilityHidden(true)
    }
}
