import SwiftUI

/// An icon, a title, a sentence, and actions, standing in for content that isn't there.
package struct EmptyState<Actions: View>: View {
    package enum Size {
        case compact
        case pane
    }

    let systemImage: String
    let title: String
    let message: String
    let size: Size
    private let actions: Actions

    package init(systemImage: String, title: String, message: String, size: Size = .compact, @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.size = size
        self.actions = actions()
    }

    package var body: some View {
        let isPane = size == .pane
        VStack(spacing: 0) {
            Image(systemName: systemImage)
                .font(.system(size: isPane ? 52 : 36, weight: .light))
                // Monochrome: `.hierarchical` over `.tertiary` all but erases a symbol's secondary layers in light mode.
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
                .padding(.bottom, isPane ? 18 : 14)
            Text(title)
                .font((isPane ? Font.title2 : .title3).weight(.semibold))
                .padding(.bottom, isPane ? 6 : 4)
            Text(message)
                .font(isPane ? .body : .callout)
                .foregroundStyle(.secondary)
            if Actions.self != EmptyView.self {
                HStack(spacing: 6) {
                    actions
                }
                .controlSize(isPane ? .regular : .small)
                // iOS's default is borderless, plain tinted text.
                .buttonStyle(.bordered)
                .padding(.top, isPane ? 18 : 14)
            }
        }
        .multilineTextAlignment(.center)
        .padding(AppMetrics.paneInset)
        .frame(maxWidth: isPane ? 460 : 300)
    }
}

extension EmptyState where Actions == EmptyView {
    package init(systemImage: String, title: String, message: String, size: Size = .compact) {
        self.init(systemImage: systemImage, title: title, message: message, size: size) { EmptyView() }
    }
}
