import SwiftUI

/// The shared sizes surfaces are built from, so a field, a pill, and a banner read as one family.
enum AppMetrics {
    /// Pills, icon tiles, and the rename field's box.
    static let badgeCornerRadius: CGFloat = 4
    /// Banners and other free-standing containers.
    static let containerCornerRadius: CGFloat = 8
    /// The inset inside a pane, such as a sheet's body.
    static let paneInset: CGFloat = 16
}

/// A tint that turns into the selected-row text color on a selected row, where the tint itself would vanish into the
/// accent highlight.
struct BadgeTint: ShapeStyle {
    let color: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.backgroundProminence == .increased ? Color(nsColor: .alternateSelectedControlTextColor) : color
    }
}

/// An icon, a title, a sentence, and actions, sized for a sidebar or a small pane.
struct CompactEmptyState<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    private let actions: Actions

    init(systemImage: String, title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                actions
            }
            .controlSize(.small)
        }
        .padding(AppMetrics.paneInset)
        .frame(maxWidth: 300)
    }
}
