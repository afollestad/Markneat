import SwiftUI

/// What `helpOnTap(_:)` shows on a touch screen.
struct HelpOnTap: ViewModifier {
    let text: String
    @State private var isShowing = false

    func body(content: Content) -> some View {
        content
            // A finger-sized target around a small glyph, without growing its layout.
            .padding(12)
            .contentShape(Rectangle())
            .padding(-12)
            .accessibilityAddTraits(.isButton)
            .onTapGesture { isShowing = true }
            .popover(isPresented: $isShowing) {
                // At a large text size it may take more than the screen leaves it.
                ScrollView {
                    Text(text)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(idealWidth: 292)
                .presentationCompactAdaptation(.popover)
            }
    }
}
