import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// A note's tags on one line under its summary: as many as fit, then how many more.
package struct SidebarRowTags: View {
    /// More never fit beside each other in a sidebar.
    static let maxShown = 12
    static let spacing: CGFloat = 4
    /// Beyond the row's line spacing, so the pills' fill clears the summary's descenders.
    package static let gapAbove: CGFloat = 3

    package init(tags: FileTags) {
        self.tags = tags
    }

    let tags: FileTags
    @Environment(\.sidebarRowSize) private var rowSize
    @Environment(\.appAccent) private var accent

    package var body: some View {
        let names = tags.tags
        if !names.isEmpty {
            let shown = Array(names.prefix(Self.maxShown))
            SidebarTagPillsLayout(pills: shown.count, spacing: Self.spacing) {
                ForEach(shown.indices, id: \.self) { index in
                    SidebarTagPill(text: shown[index], accent: Color(platform: accent))
                }
                // One per number of pills that may fit, saying how many more there are: the layout shows one.
                ForEach(1...shown.count, id: \.self) { fitting in
                    if names.count > fitting {
                        SidebarTagPill(text: "+\(names.count - fitting)", accent: Color(platform: accent))
                    }
                }
            }
            .font(Self.font(for: rowSize))
            .clipped()
            .padding(.trailing, SidebarRowMetrics.trailingGap)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tags: \(names.joined(separator: ", "))")
        }
    }

    /// One size below the summary's (`SidebarRowSummary`), except at small, whose summary is already the smallest size:
    /// `.caption2` is only bolder.
    static func font(for rowSize: SidebarRowSize) -> Font {
        rowSize == .large ? .callout : .caption
    }
}

struct SidebarTagPill: View {
    let text: String
    let accent: Color

    var body: some View {
        Text(verbatim: text)
            .lineLimit(1)
            .foregroundStyle(BadgeTint(color: Color.primary.opacity(0.7)))
            .padding(.horizontal, 5)
            .background(Capsule().fill(BadgeTint(color: accent).opacity(0.16)))
    }
}

/// Lays `pills` pills out in a line, at least one, then the badge saying how many didn't fit: the subview after them for
/// each number of pills that may, which a SwiftUI layout can't relabel. The rest go past the trailing edge, which the
/// view clips.
private struct SidebarTagPillsLayout: Layout {
    let pills: Int
    let spacing: CGFloat

    struct Cache {
        /// Each subview's ideal size, measured once rather than at every width.
        var sizes: [CGSize]?
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache()
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let frames = arrange(subviews, in: proposal.width ?? .infinity, cache: &cache).compactMap { $0 }
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        // As measured: bounds are the width of what was measured to fit, which summed again may not.
        let frames = arrange(subviews, in: proposal.width ?? .infinity, cache: &cache)
        let sizes = cache.sizes ?? []
        for index in subviews.indices {
            let frame = frames.indices.contains(index) ? frames[index] : nil
            let size = frame?.size ?? sizes[index]
            let origin = frame?.origin ?? CGPoint(x: bounds.width + spacing, y: 0)
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(size))
        }
    }

    /// Frames for the pills that fit in `width`, then their badge; `nil` for the subviews left out.
    private func arrange(_ subviews: Subviews, in width: CGFloat, cache: inout Cache) -> [CGRect?] {
        let sizes = cache.sizes ?? subviews.map { $0.sizeThatFits(.unspecified) }
        cache.sizes = sizes
        let pills = min(pills, sizes.count)
        guard pills > 0 else {
            return []
        }
        // The badge for `fitting` pills, when some are left over.
        let badge = { (fitting: Int) -> Int? in pills + fitting - 1 < sizes.count ? pills + fitting - 1 : nil }
        let needed = { (fitting: Int) -> CGFloat in
            let shown = (0..<fitting).map { sizes[$0].width } + [badge(fitting).map { sizes[$0].width }].compactMap { $0 }
            return shown.reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
        }
        // At least the first, shortened to fit.
        let fitting = (1...pills).last { needed($0) <= width } ?? 1
        var frames = [CGRect?](repeating: nil, count: sizes.count)
        var offset: CGFloat = 0
        for index in 0..<fitting {
            var size = sizes[index]
            if fitting == 1 {
                size.width = max(min(size.width, width - (needed(1) - size.width)), 0)
            }
            frames[index] = CGRect(origin: CGPoint(x: offset, y: 0), size: size)
            offset += size.width + spacing
        }
        if let badge = badge(fitting) {
            frames[badge] = CGRect(origin: CGPoint(x: offset, y: 0), size: sizes[badge])
        }
        return frames
    }
}
