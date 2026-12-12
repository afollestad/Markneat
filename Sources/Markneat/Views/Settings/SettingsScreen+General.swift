import MarkneatUI
import SwiftUI

/// Which app opens Markdown files, and making it Markneat.
struct GeneralSettingsPage: View {
    let model: DefaultAppModel

    var body: some View {
        SettingsFormSection("Default App") {
            SettingsFormRow(showsDivider: false) {
                SettingsResponsiveControlRow(
                    "Markdown files",
                    helpText: "The app Finder opens .md files in.",
                    horizontalControlSizing: .intrinsic
                ) {
                    // The row's title is hidden from VoiceOver, so each control names the files itself.
                    if model.isDefaultMarkdownApp {
                        Label("Open in Markneat", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Markdown files open in Markneat")
                    } else {
                        Button("Make Default") {
                            Task { await model.makeDefaultMarkdownApp() }
                        }
                        .disabled(model.isMakingDefault)
                        .accessibilityLabel("Make Markneat the default app for Markdown files")
                    }
                }
            }
            if let error = model.defaultAppError {
                SettingsFormRow(showsDivider: false) {
                    SettingsErrorLabel(error)
                }
            }
        }
    }
}
