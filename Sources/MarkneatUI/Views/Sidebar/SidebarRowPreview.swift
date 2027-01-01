import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// What a note row's hover popover shows.
package struct SidebarRowPreviewContent {
    let name: String
    let summary: FileSummary?
    let tags: FileTags?
    /// The popover sits outside the list, whose size it would otherwise not follow.
    var rowSize = SidebarRowSize.medium

    package init(name: String, summary: FileSummary?, tags: FileTags?, rowSize: SidebarRowSize = .medium) {
        self.name = name
        self.summary = summary
        self.tags = tags
        self.rowSize = rowSize
    }

    /// Read when the popover would show, not on hover: a summary still being written then may have arrived.
    package var hasDetails: Bool {
        if case .text = summary?.state {
            return true
        }
        return !(tags?.tags.isEmpty ?? true)
    }
}

/// A note's name, its whole summary, and every tag, for a row that shows only what fits.
package struct SidebarRowPreview: View {
    static let maxWidth: CGFloat = 280
    private static let inset: CGFloat = 10
    package static let fullWidth = maxWidth + 2 * inset

    package init(content: SidebarRowPreviewContent, accent: PlatformColor) {
        self.content = content
        self.accent = accent
    }

    let content: SidebarRowPreviewContent
    let accent: PlatformColor

    package var body: some View {
        SidebarRowPreviewWidth(maxWidth: Self.maxWidth) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: content.name)
                    .font(nameFont)
                if case .text(let text) = content.summary?.state {
                    Text(verbatim: text)
                        .font(SidebarRowSummary.font(for: content.rowSize))
                        .foregroundStyle(.secondary)
                }
                if let tasks = content.summary?.tasks, tasks.total > 0 {
                    SidebarTasksLabel(tasks: tasks, font: SidebarRowSummary.font(for: content.rowSize))
                }
                if let names = content.tags?.tags, !names.isEmpty {
                    SidebarTagFlowLayout(spacing: SidebarRowTags.spacing) {
                        ForEach(names.indices, id: \.self) { index in
                            SidebarTagPill(text: names[index], accent: Color(platform: accent))
                        }
                    }
                    .font(SidebarRowTags.font(for: content.rowSize))
                    .padding(.top, 2)
                }
            }
        }
        .padding(Self.inset)
    }

    /// The row's name size, bold, as the summary's and tags' follow theirs.
    private var nameFont: Font {
        switch content.rowSize {
        case .small:
            .subheadline.weight(.semibold)
        case .large:
            .title3.weight(.semibold)
        default:
            .headline
        }
    }
}

/// Its content's ideal width, up to `maxWidth`: a fixed width would leave a short note's popover mostly empty.
private struct SidebarRowPreviewWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else {
            return .zero
        }
        let width = min(content.sizeThatFits(.unspecified).width, maxWidth)
        return content.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Pills in lines, starting a new line where the next doesn't fit; one wider than the line is shortened.
private struct SidebarTagFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, in: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
                lineHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
