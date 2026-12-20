import AppIntents
import MarkneatWidgetIntents

/// Siri's phrases for a note of dictated text, which also list it in Spotlight and Shortcuts. The Mac's, iOS's, and the
/// watch's providers list the same phrases.
struct MarkneatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NewNoteWithTextIntent(),
            phrases: [
                "New note in \(.applicationName)",
                "Make a note in \(.applicationName)",
                "Add a note to \(.applicationName)",
                "Make a \(.applicationName) note"
            ],
            shortTitle: "New Note with Text",
            systemImageName: "square.and.pencil"
        )
    }
}
