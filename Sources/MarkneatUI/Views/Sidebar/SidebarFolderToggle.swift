import MarkneatEditorCore
import SwiftUI

/// A folder's icon, which opens and closes it where an outline's caret would: a closed folder in grey, or an open one
/// filled with the accent.
package struct SidebarFolderToggle: View {
    let isExpanded: Bool
    let toggle: @MainActor () -> Void

    package static func animation(reducesMotion: Bool) -> Animation? {
        reducesMotion ? nil : .smooth(duration: 0.25)
    }

    package init(isExpanded: Bool, toggle: @escaping @MainActor () -> Void) {
        self.isExpanded = isExpanded
        self.toggle = toggle
    }

    package var body: some View {
        Button(action: toggle) {
            EmptyView()
        }
        .buttonStyle(SidebarFolderToggleStyle(isExpanded: isExpanded))
        .tooltipOnly(isExpanded ? "Collapse folder" : "Expand folder")
        .accessibilityLabel(isExpanded ? "Collapse folder" : "Expand folder")
    }
}

private struct SidebarFolderToggleStyle: ButtonStyle {
    let isExpanded: Bool

    func makeBody(configuration: Configuration) -> some View {
        SidebarFolderIcon(isOpen: isExpanded, isPressed: configuration.isPressed)
    }
}

/// Brightens under the pointer and more while pressed; a view of its own, since `@State` can't live in a `ButtonStyle`.
private struct SidebarFolderIcon: View {
    let isOpen: Bool
    let isPressed: Bool

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appAccent) private var accent
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let emphasis = isPressed ? 0.15 : isHovered && isEnabled ? 0.1 : 0
        // Closed, a grey made from the label color: `.secondary`, already half transparent, all but vanished from the
        // sidebar's translucent background in dark mode.
        let tint = isOpen ? Color(platform: accent).opacity(0.85 + emphasis) : Color.primary.opacity(0.7 + emphasis)
        SidebarRowIcon(isOpen ? "folder.fill" : "folder", tint: tint)
            // A selected row's icon is its text color at full strength, which can't brighten, so it dims instead.
            .opacity(prominence == .increased ? 1 - 2 * emphasis : 1)
            // Clicks just above or below the glyph, shorter than the row's text, still reach it.
            .frame(minHeight: 16)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
