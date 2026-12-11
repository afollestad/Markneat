import CoreGraphics

/// Where a document laid out for print breaks into pages: between blocks wherever it can, keeping each block whole, and
/// a heading on the page of what follows it; a block taller than a page, or shown in segments, breaks between its
/// lines.
nonisolated package enum PrintPagination {
    /// One block as laid out: where it starts (below the gap above it, so no page starts with that space) and ends, and
    /// whether it goes to the next page with the block after it, as a heading does.
    package struct Item: Equatable {
        package let top: CGFloat
        package let bottom: CGFloat
        package let keepsWithNext: Bool
        /// One of the segments a long block shows in: kept whole, a short one would leave a page's end blank mid-block.
        package var isSegment = false

        package init(top: CGFloat, bottom: CGFloat, keepsWithNext: Bool, isSegment: Bool = false) {
            self.top = top
            self.bottom = bottom
            self.keepsWithNext = keepsWithNext
            self.isSegment = isSegment
        }
    }

    /// Whether `item` breaks between its lines where a page ends, rather than going to the next page whole.
    package static func breaksBetweenLines(_ item: Item, pageHeight: CGFloat) -> Bool {
        item.isSegment || item.bottom - item.top > pageHeight
    }

    /// The pages, as ranges of the layout's y. `lineBottoms` gives where each line of item `index` ends, down from its
    /// top, and is asked only of items that `breaksBetweenLines`.
    package static func pages(count: Int, item: (Int) -> Item, pageHeight: CGFloat, lineBottoms: (Int) -> [CGFloat]) -> [Range<CGFloat>] {
        guard count > 0, pageHeight > 0 else {
            return []
        }
        var pages: [Range<CGFloat>] = []
        var pageTop = item(0).top
        var index = 0
        while index < count {
            let current = item(index)
            guard current.bottom - pageTop > pageHeight else {
                index += 1
                continue
            }
            if !breaksBetweenLines(current, pageHeight: pageHeight) {
                // It goes to the next page whole, and the headings just above it with it.
                var cut = pageEnd(before: index, pageTop: pageTop, item: item)
                if cut <= pageTop {
                    // Nothing above it on this page to leave behind.
                    cut = pageTop + pageHeight
                }
                // The gap above it may run past the page's end; the page ends there, and the next starts at the block.
                pages.append(pageTop..<min(cut, pageTop + pageHeight))
                pageTop = cut
                // The headings that came along may not fit with it; look again.
                continue
            }
            let lines = lineBottoms(index).map { current.top + $0 }
            while current.bottom - pageTop > pageHeight {
                let cut = pageEnd(within: index, lines: lines, pageTop: pageTop, pageHeight: pageHeight, item: item)
                pages.append(pageTop..<min(cut, pageTop + pageHeight))
                pageTop = cut
            }
            index += 1
        }
        let end = item(count - 1).bottom
        if end > pageTop {
            pages.append(pageTop..<end)
        }
        return pages
    }

    /// Where the page ends for item `index` to start the next one: above it, and above the headings just before it,
    /// unless they open this page, which would leave it empty.
    private static func pageEnd(before index: Int, pageTop: CGFloat, item: (Int) -> Item) -> CGFloat {
        var cut = item(index).top
        var previous = index - 1
        while previous >= 0, item(previous).keepsWithNext {
            let top = item(previous).top
            guard top > pageTop else {
                return item(index).top
            }
            cut = top
            previous -= 1
        }
        return cut
    }

    /// Where the page starting at `pageTop` ends inside item `index`, which `breaksBetweenLines`: after the last of its
    /// `lines` that fits. Always below `pageTop`, so every page holds something.
    private static func pageEnd(within index: Int, lines: [CGFloat], pageTop: CGFloat, pageHeight: CGFloat, item: (Int) -> Item) -> CGFloat {
        let limit = pageTop + pageHeight
        if let line = lines.last(where: { $0 > pageTop && $0 <= limit }) {
            return line
        }
        if item(index).top > pageTop {
            // Not even its first line fits below what's above it: it starts the next page.
            return pageEnd(before: index, pageTop: pageTop, item: item)
        }
        // One line taller than a page is cut where the page ends.
        return limit
    }
}
