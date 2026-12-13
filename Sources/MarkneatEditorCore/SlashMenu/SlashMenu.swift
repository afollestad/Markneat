import SwiftUI

/// What the slash menu shows: the items matching what's typed after the `/`, and the one Return would choose. The
/// keyboard stays in the paragraph being typed in, which moves the choice (↑, ↓) and chooses it (Return); a click
/// chooses too.
@MainActor
@Observable
package final class SlashMenuModel {
    package struct Row: Identifiable, Equatable {
        package let id: Int
        package let title: String
        package let symbol: String

        package init(id: Int, title: String, symbol: String) {
            self.id = id
            self.title = title
            self.symbol = symbol
        }
    }

    package var rows: [Row] = []
    package var selected = 0
    package var onChoose: (Int) -> Void = { _ in }

    package init() {}

    package func move(by step: Int) {
        guard !rows.isEmpty else {
            return
        }
        selected = (selected + step + rows.count) % rows.count
    }
}

package struct SlashMenu: View {
    package let model: SlashMenuModel
    package let accent: Color

    package init(model: SlashMenuModel, accent: Color) {
        self.model = model
        self.accent = accent
    }

    /// The menu's size for `rows` items, which the list places it by: SwiftUI hasn't laid out new rows yet when it does.
    package static func size(rows: Int) -> CGSize {
        CGSize(width: 240, height: min(CGFloat(rows) * 30 + 12, 260))
    }

    package var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { offset, row in
                        SlashMenuRow(row: row, isSelected: offset == model.selected, accent: accent)
                            .id(row.id)
                            .onTapGesture {
                                model.onChoose(offset)
                            }
                            .onHover { inside in
                                if inside {
                                    model.selected = offset
                                }
                            }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selected) { _, selected in
                if model.rows.indices.contains(selected) {
                    proxy.scrollTo(model.rows[selected].id)
                }
            }
        }
        .frame(width: Self.size(rows: model.rows.count).width, height: Self.size(rows: model.rows.count).height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Insert")
    }
}

private struct SlashMenuRow: View {
    let row: SlashMenuModel.Row
    let isSelected: Bool
    let accent: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: row.symbol)
                .frame(width: 18)
                // Not `.secondary`, which iOS draws nothing with here, over the material.
                .foregroundStyle(isSelected ? .white : Color.primary.opacity(0.6))
            Text(row.title)
                .foregroundStyle(isSelected ? .white : .primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(isSelected ? accent : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
