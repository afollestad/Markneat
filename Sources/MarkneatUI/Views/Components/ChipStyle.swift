import MarkneatEditorCore
import SwiftUI

/// A capsule button, tinted with the accent while selected.
package struct ChipStyle: ButtonStyle {
    let isSelected: Bool
    /// Tighter, for a chip in a sidebar.
    var isCompact = false
    @Environment(\.appAccent) private var accent

    package init(isSelected: Bool, isCompact: Bool = false) {
        self.isSelected = isSelected
        self.isCompact = isCompact
    }

    package func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, isCompact ? 8 : 12)
            .padding(.vertical, isCompact ? 3 : 6)
            .background(Capsule().fill(
                isSelected
                    ? Color(platform: accent).opacity(configuration.isPressed ? 0.32 : 0.22)
                    : Color.secondary.opacity(configuration.isPressed ? 0.2 : 0.1)
            ))
            .foregroundStyle(isSelected ? Color(platform: accent) : Color.primary)
    }
}
