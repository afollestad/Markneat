import CoreGraphics
import MarkneatKit
@testable import MarkneatWatch
import SwiftUI
import Testing

extension SnapshotTests {
    @Test func text() throws {
        try assertBlocksSnapshot("""
            # Lisbon

            Trams with **bold**, _italic_, `code`, ~~gone~~, <u>under</u>, a note[^1] and [Porto](Porto.md).

            ## Days

            > A quote with **bold**
            > > and one inside

            ---

            <p align="center">Centered</p>

            [^1]: The footnote.
            """)
    }

    @Test func lists() throws {
        try assertBlocksSnapshot("""
            1. First
            2. Second
               - Nested
                 - Deeper
                   - Deepest
            3. Third

            - [x] Packed
            - [ ] Tickets with a name long enough to wrap

            99. Ninety-nine
            100. A hundred, wider
            """)
    }

    @Test func rightToLeft() throws {
        try assertBlocksSnapshot("""
            # שלום

            > ציטוט עם **הדגשה**

            1. ראשון
            2. שני
               - [x] משימה

            <p align="left">שמאל</p>

            English after.
            """)
    }

    @Test func codeTableAndFrontMatter() throws {
        try assertBlocksSnapshot("""
            ---
            tags: [travel, food]
            city: Lisbon
            ---
            ```swift
            let city = "Lisbon" // a comment wider than the screen
            for day in 1...3 { print(day) }
            ```

            | City | Days |
            |:-----|-----:|
            | Lisbon | 3 |
            | Porto | **2** |
            """)
    }

    @Test func editMode() throws {
        try assertBlocksSnapshot("""
            # Trip

            Tickets for **two**.

            - [ ] Tickets
            - [x] Hotel

            ```
            code
            ```
            """, editing: true)
    }

    @Test func image() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 300, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 150))
        let image = try #require(context.makeImage())
        try assertWatchSnapshot(LoadedImage(image: image, alt: "Tram"))
    }

    @Test func sketch() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 300, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setLineWidth(8)
        context.setLineCap(.round)
        context.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.strokeLineSegments(between: [CGPoint(x: 30, y: 40), CGPoint(x: 270, y: 110)])
        context.setStrokeColor(CGColor(srgbRed: 0.9, green: 0.2, blue: 0.2, alpha: 1))
        context.strokeLineSegments(between: [CGPoint(x: 30, y: 110), CGPoint(x: 270, y: 40)])
        let image = try #require(context.makeImage())
        try assertWatchSnapshot(LoadedImage(image: image, alt: "Sketch", isSketch: true))
    }

    /// `editing` draws edit mode, tinting the paragraphs and headings it edits.
    private func assertBlocksSnapshot(
        _ markdown: String,
        editing: Bool = false,
        testName: String = #function,
        line: UInt = #line
    ) throws {
        let reading = NoteReading(MarkdownParser.parse(SourceBuffer(markdown + "\n")))
        try assertWatchSnapshot(
            VStack(alignment: .leading, spacing: 8) {
                ForEach(reading.blocks) { block in
                    BlockRow(
                        block: block,
                        note: nil,
                        toggle: editing ? { _ in } : nil,
                        edit: editing && Self.holdsText(block) ? {} : nil,
                        scrolls: false
                    )
                }
            },
            testName: testName,
            line: line
        )
    }

    private static func holdsText(_ block: ReadingBlock) -> Bool {
        switch block.content {
        case .paragraph, .heading:
            true
        default:
            false
        }
    }
}
