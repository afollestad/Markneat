import Testing

@testable import MarkneatEditor

/// How a block's model text lines up with a view that shows more of it (spaces a save dropped).
@MainActor
struct ShownDriftTests {
    private static func units(_ string: String) -> [UInt16] {
        Array(string.utf16)
    }

    /// Each model offset shows where its text does, and a range's end just past the text before it; each shown offset
    /// counts the model's text before it.
    @Test
    func offsetsMapWhereTheTextShows() throws {
        let drift = try #require(ShownDrift(model: Self.units("c\td"), shown: Self.units("c \td")))
        #expect((0...4).map { drift.modelOffset(ofShown: $0) } == [0, 1, 1, 2, 3])
        #expect((0...3).map { drift.shownOffset(ofModel: $0, endingRange: false) } == [0, 2, 3, 4])
        #expect((0...3).map { drift.shownOffset(ofModel: $0, endingRange: true) } == [0, 1, 3, 4])
    }

    /// Only a view showing the model's text with more in it drifts; any other difference maps nothing.
    @Test
    func onlyTextWithMoreInItDrifts() {
        #expect(ShownDrift(model: Self.units("abc"), shown: Self.units("abc")) == nil)
        #expect(ShownDrift(model: Self.units("abd"), shown: Self.units("abc ")) == nil)
        #expect(ShownDrift(model: Self.units("abc "), shown: Self.units("abc")) == nil)
    }
}
