import SwiftUI

/// The toolbar's source switch, drawn on while the window shows source.
package struct SourceToggle: View {
    let isOn: Bool
    let toggle: () -> Void

    package static let symbol = "chevron.left.forwardslash.chevron.right"

    /// Names what a press does, not the mode: a Mac toolbar's overflow menu lists the toggle without its state.
    package static func title(isOn: Bool) -> String {
        (isOn ? MenuCommand.toggleSource.alternateTitle : nil) ?? MenuCommand.toggleSource.title
    }

    package init(isOn: Bool, toggle: @escaping () -> Void) {
        self.isOn = isOn
        self.toggle = toggle
    }

    package var body: some View {
        // Ignores the new value: `WorkspaceWindowModel.toggleSource()` flips the pending mode itself, so a second click
        // before the first lands takes it back, and the toggle draws on only once the switch has.
        Toggle(isOn: Binding(get: { isOn }, set: { _ in toggle() })) {
            Label(Self.title(isOn: isOn), systemImage: Self.symbol)
        }
        .toggleStyle(.button)
        .tooltipOnly(Self.title(isOn: isOn))
        // VoiceOver reads the toggle's state after it, so its name stays put.
        .accessibilityLabel(MenuCommand.toggleSource.title)
    }
}
