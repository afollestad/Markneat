import AppKit
import SwiftUI
import Testing

extension SnapshotTests {
    /// Without `primeFieldHeights(for:)`, a wrong height is still chance: this many rounds, texts, and fields make one
    /// likely. The fonts alternate, or a stale height would be the right one.
    @Test
    func fieldsTakeTheirOwnFontsHeight() async {
        let fonts = [Font.title3, .callout]
        let size = CGSize(width: 300, height: 600)
        var heights = [Set<CGFloat>](repeating: [], count: fonts.count)
        for round in 0..<300 {
            autoreleasepool {
                let index = round % fonts.count
                // No size comes twice, so each text has a font of its own.
                let sizes = (0..<12).map { 10 + CGFloat($0) + CGFloat(round) * 0.001 }
                let content = VStack(spacing: 0) {
                    ForEach(sizes, id: \.self) { Text("a").font(.system(size: $0)) }
                    FieldsInEveryWeight(font: fonts[index]).textFieldStyle(.plain)
                }
                let root = AnyView(content.frame(width: size.width, height: size.height, alignment: .top))
                let (window, controller) = openSnapshotWindow(root, size: size, fieldFont: fonts[index])
                defer { closeSnapshotWindow(window, controller: controller) }
                heights[index].formUnion(Self.editableFields(in: controller.view).map(\.frame.height))
            }
            // The other suites' tests share the main actor.
            await Task.yield()
        }
        #expect(heights.map(\.count) == [1, 1], "\(heights)")
        #expect(heights[0] != heights[1])
    }

    private static func editableFields(in view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField, field.isEditable {
            return [field]
        }
        return view.subviews.flatMap(editableFields)
    }
}
