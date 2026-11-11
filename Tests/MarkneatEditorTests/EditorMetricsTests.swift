import Testing

@testable import MarkneatEditor

struct EditorMetricsTests {
    @Test
    func headingsSitCloserToWhatFollowsThanParagraphsDo() {
        let paragraphToParagraph = EditorMetrics.gap(after: .paragraph, before: .paragraph)
        #expect(EditorMetrics.gap(after: .heading, before: .paragraph) < paragraphToParagraph)
        #expect(EditorMetrics.gap(after: .heading, before: .paragraph) > 0)
    }

    @Test
    func sectionsSeparateAtLeastAsMuchAsParagraphs() {
        #expect(EditorMetrics.gap(after: .paragraph, before: .heading) >= EditorMetrics.gap(after: .paragraph, before: .paragraph))
    }

    @Test
    func listItemsStayTighterThanParagraphs() {
        #expect(EditorMetrics.gap(after: .listItem, before: .listItem) < EditorMetrics.gap(after: .paragraph, before: .paragraph))
        #expect(EditorMetrics.gap(after: .listItem, before: .paragraph) == EditorMetrics.paragraphGap)
    }
}
