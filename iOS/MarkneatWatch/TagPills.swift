import SwiftUI

/// A tag as the Mac's sidebar draws it (`SidebarTagPill`): no `#`, which would read as something to type.
struct TagPill: View {
    static let spacing: CGFloat = 4

    let text: String
    /// Past half a one-line body pill's height at every text size, so only a wrapped pill rounds less than a capsule.
    @ScaledMetric(relativeTo: .body) private var maxCornerRadius: CGFloat = 12

    var body: some View {
        Text(verbatim: text)
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(.tint.opacity(0.3), in: PillShape(maxCornerRadius: maxCornerRadius))
    }
}

/// A note's tags on one line, as many as fit and then how many more, so a row keeps its height.
struct TagPillsLine: View {
    /// More never fit across a watch.
    private static let maxShown = 6

    let tags: [String]

    var body: some View {
        if !tags.isEmpty {
            let shown = Array(tags.prefix(Self.maxShown))
            // The most pills that fit; the last, which shortens its pill, when even one doesn't.
            ViewThatFits(in: .horizontal) {
                ForEach((1...shown.count).reversed(), id: \.self) { fitting in
                    HStack(spacing: TagPill.spacing) {
                        ForEach(0..<fitting, id: \.self) { TagPill(text: shown[$0]) }
                        if tags.count > fitting {
                            TagPill(text: "+\(tags.count - fitting)")
                                .layoutPriority(1)
                        }
                    }
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tags: \(tags.joined(separator: ", "))")
        }
    }
}

struct TagPillsFlow: View {
    let tags: [String]
    var title = "Tags"

    var body: some View {
        TagFlowLayout(spacing: TagPill.spacing) {
            ForEach(tags.indices, id: \.self) { TagPill(text: tags[$0]) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(tags.joined(separator: ", "))")
    }
}

/// A capsule around a line, and a rounded rectangle around a tag too long for one.
private nonisolated struct PillShape: Shape {
    let maxCornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: min(rect.height / 2, maxCornerRadius), style: .circular).path(in: rect)
    }
}

/// Pills in lines, starting a new line where the next doesn't fit; one wider than the line wraps within it.
private struct TagFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // As measured: bounds are the widest line's width, which rounded down would wrap its last pill.
        for (subview, frame) in zip(subviews, arrange(subviews, in: proposal.width ?? .infinity)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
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
