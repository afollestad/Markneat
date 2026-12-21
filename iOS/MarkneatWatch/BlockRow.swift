import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// One block of a note, beside the quote bars and list markers it sits in.
struct BlockRow: View {
    let block: ReadingBlock
    let note: NoteEditor?
    var follow: (String) -> Void = { _ in }
    /// Ticks the task box at a depth of its containers; `nil` while the note can't change.
    var toggle: ((Int) -> Void)?
    /// Opens the block's editor; `nil` when it can't.
    var edit: (() -> Void)?
    /// Off for a snapshot, which can't draw a `ScrollView`.
    var scrolls = true

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(block.containers.indices, id: \.self) { index in
                ContainerGutter(container: block.containers[index], toggle: toggle.map { toggle in { toggle(index) } })
            }
            content
                .frame(maxWidth: .infinity, alignment: alignment)
                .multilineTextAlignment(textAlignment)
                .modifier(EditTarget(edit: edit))
        }
        // So a quote's bar is as tall as what it holds.
        .fixedSize(horizontal: false, vertical: true)
        .modifier(BlockDirection(direction: block.direction))
    }

    @ViewBuilder
    private var content: some View {
        switch block.content {
        case .paragraph(let text):
            Text(ReadingText.shown(text, links: edit == nil))
        case .heading(let text, let level):
            Text(ReadingText.shown(text, links: edit == nil))
                .font(level == 1 ? .title3 : level == 2 ? .headline : .subheadline)
                .bold()
                .accessibilityAddTraits(.isHeader)
        case .image(let image):
            NoteImageView(image: image, note: note, follow: follow)
        case .code(let code):
            panel {
                Text(ReadingText.code(code))
                    .font(.system(.caption2, design: .monospaced))
            }
        case .table(let table):
            panel { TableContent(table: table) }
        case .divider:
            // Alone, as the row's `HStack` would stand it upright.
            VStack { Divider() }
        case .frontMatter(let frontMatter):
            FrontMatterContent(frontMatter: frontMatter)
        case .source(let source):
            Text(source)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func panel(_ content: () -> some View) -> some View {
        Group {
            if scrolls {
                ScrollView(.horizontal) { content().padding(6) }
            } else {
                // Laid out as the scroll view does: the content at its ideal width, in the width offered.
                content()
                    .padding(6)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelBackground()
    }

    private var alignment: Alignment {
        switch textAlignment {
        case .center: .center
        case .trailing: .trailing
        case .leading: .leading
        }
    }

    /// `left` and `right` are sides, not ends: the leading one flips in a right-to-left block.
    private var textAlignment: TextAlignment {
        let rightToLeft = block.direction == .rightToLeft
        switch block.alignment {
        case .center: return .center
        case .natural: return .leading
        case .left: return rightToLeft ? .trailing : .leading
        case .right: return rightToLeft ? .leading : .trailing
        }
    }
}

extension View {
    /// The dark gray rounded fill that sets a block apart from the note's text.
    func panelBackground(_ shown: Bool = true) -> some View {
        background(shown ? .white.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct ContainerGutter: View {
    let container: ReadingContainer
    let toggle: (() -> Void)?
    @ScaledMetric private var width = 18.0

    var body: some View {
        switch container {
        case .quote:
            Rectangle()
                .fill(.secondary)
                .frame(width: 2)
                .frame(maxHeight: .infinity)
                .padding(.trailing, 2)
                .accessibilityHidden(true)
        case .item(let marker):
            // A stack, as a `Group` left empty takes no frame and drops the item's indent. A marker wider than the
            // gutter ("100.") widens its own row's rather than shrinking past reading.
            VStack {
                if let marker {
                    MarkerView(marker: marker, toggle: toggle)
                }
            }
            .frame(minWidth: width, alignment: .trailing)
        }
    }
}

private struct MarkerView: View {
    let marker: ReadingMarker
    let toggle: (() -> Void)?

    var body: some View {
        switch marker {
        case .bullet(let depth):
            // U+FE0E, or watchOS draws the square as an emoji.
            Text(["•", "◦", "▪\u{FE0E}"][depth % 3])
                .accessibilityHidden(true)
        case .number(let number):
            Text(number)
                .monospacedDigit()
                .fixedSize()
        case .task(let checked):
            let box = Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(checked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            if let toggle {
                // Taps a little past the box count too, without moving it.
                Button(action: toggle) {
                    box.padding(6).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(-6)
                .accessibilityLabel(checked ? "Done" : "To do")
                .accessibilityAddTraits(.isToggle)
            } else {
                box
                    .accessibilityLabel(checked ? "Done" : "To do")
            }
        case .footnote(let number):
            Text("\(number).")
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(.secondary)
                .accessibilityLabel("Footnote \(number)")
        }
    }
}

/// A block edit mode lets change: tinted, and opening its editor on a tap. The tint reaches past the text rather than
/// padding it, which would wrap it anew as edit mode turns on.
private struct EditTarget: ViewModifier {
    let edit: (() -> Void)?

    func body(content: Content) -> some View {
        if let edit {
            content
                .background {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.tint.opacity(0.2))
                        .padding(-3)
                }
                .contentShape(.rect)
                .onTapGesture(perform: edit)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Edits its text")
        } else {
            content
        }
    }
}

private struct BlockDirection: ViewModifier {
    let direction: HTMLDisplay.Direction

    func body(content: Content) -> some View {
        switch direction {
        case .natural:
            content
        case .leftToRight:
            content.environment(\.layoutDirection, .leftToRight)
        case .rightToLeft:
            content.environment(\.layoutDirection, .rightToLeft)
        }
    }
}
