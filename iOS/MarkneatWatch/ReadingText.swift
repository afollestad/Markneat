import MarkneatKit
import SwiftUI

/// A reading's text in SwiftUI's attributes.
enum ReadingText {
    /// `links` off shows links as text, so a tap reaches the block's gesture.
    static func shown(_ text: AttributedString, links: Bool = true) -> AttributedString {
        var shown = text
        if !links {
            shown.link = nil
        }
        for (underlined, range) in text.runs[ReadingUnderline.self] where underlined == true {
            shown[range].underlineStyle = .single
        }
        for (number, range) in text.runs[ReadingFootnote.self] where number != nil {
            shown[range].font = .caption2
            shown[range].baselineOffset = 5
        }
        return shown
    }

    /// Code colored by its tokens, in the palette's dark colors.
    static func code(_ code: ReadingCode) -> AttributedString {
        var text = AttributedString(code.text)
        for token in code.tokens {
            guard let range = Range(token.range, in: code.text).flatMap({ Range($0, in: text) }) else {
                continue
            }
            let hex = CodePalette.colors(for: token.kind).dark
            text[range].foregroundColor = Color(
                red: Double((hex >> 16) & 0xFF) / 255,
                green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255
            )
        }
        return text
    }
}

struct TableContent: View {
    let table: ReadingTable

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
            ForEach(table.rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(table.rows[row].indices, id: \.self) { column in
                        Text(ReadingText.shown(table.rows[row][column]))
                            .bold(row == 0)
                            .gridColumnAlignment(alignment(of: column))
                    }
                }
                if row == 0, table.rows.count > 1 {
                    Divider()
                }
            }
        }
        .font(.footnote)
    }

    private func alignment(of column: Int) -> HorizontalAlignment {
        switch column < table.alignments.count ? table.alignments[column] : .none {
        case .center: .center
        case .right: .trailing
        case .none, .left: .leading
        }
    }
}

/// Front matter as the editor's header shows it: the tags, then each field's name and value.
struct FrontMatterContent: View {
    let frontMatter: ReadingFrontMatter

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !frontMatter.tags.isEmpty {
                Text(frontMatter.tags.map { "#" + $0 }.joined(separator: " "))
                    .foregroundStyle(.tint)
            }
            ForEach(frontMatter.fields.indices, id: \.self) { index in
                let field = frontMatter.fields[index]
                VStack(alignment: .leading, spacing: 0) {
                    Text(field.name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(field.value)
                }
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }
}
