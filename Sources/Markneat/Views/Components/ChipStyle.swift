import SwiftUI

/// A capsule button, tinted with the accent while selected.
struct ChipStyle: ButtonStyle {
    let isSelected: Bool
    /// Tighter, for a chip in a sidebar.
    var isCompact = false
    @Environment(\.appAccent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, isCompact ? 8 : 12)
            .padding(.vertical, isCompact ? 3 : 6)
            .background(Capsule().fill(
                isSelected
                    ? Color(nsColor: accent).opacity(configuration.isPressed ? 0.32 : 0.22)
                    : Color.secondary.opacity(configuration.isPressed ? 0.2 : 0.1)
            ))
            .foregroundStyle(isSelected ? Color(nsColor: accent) : Color.primary)
    }
}
