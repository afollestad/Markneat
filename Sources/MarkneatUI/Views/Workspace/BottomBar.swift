import SwiftUI

/// The strip along a pane's bottom edge: the sidebar's footer, the word count under the open file, and an empty one
/// under what stands in for a file. It gives them one height, so their dividers meet in a single line across the window;
/// a height each bar drew from its own padding left a step between them, as their fonts and controls differ.
package struct BottomBar<Content: View>: View {
    @ViewBuilder let content: Content

    package init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    package var body: some View {
        // The divider sits in a stack of its own, which keeps it horizontal whatever stack holds the bar.
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                content
            }
            .padding(.horizontal, 12)
            .frame(height: bottomBarHeight)
        }
        // Not on into the safe area below (an iPhone's home indicator), where the content would sit off its fill's middle,
        // and whose height SwiftUI reports the same when a keyboard covers it.
        .background(.bar, ignoresSafeAreaEdges: [.top, .horizontal])
    }
}

/// Outside `BottomBar`, which as a generic type can't hold a stored constant.
private let bottomBarHeight: CGFloat = 28
