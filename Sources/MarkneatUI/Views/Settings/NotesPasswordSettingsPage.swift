import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// The account's notes password, and how this device unlocks and locks what's under it.
package struct NotesPasswordSettingsPage: View {
    let notes: NotesLockService
    @State private var form: NotesPasswordModel?

    package init(notes: NotesLockService) {
        self.notes = notes
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
            SettingsFormSection("Password") {
                if notes.hasPassword {
                    passwordRow("Current password", button: "Change…", spoken: "Change Password", opens: .change)
                    passwordRow(
                        "Forgot password",
                        helpText: "Sets a new one. Notes locked with the old one stay locked, unless this \(PlatformWords.device) can open them.",
                        button: "Reset…",
                        spoken: "Reset Forgotten Password",
                        opens: .reset,
                        showsDivider: false
                    )
                } else {
                    passwordRow("No password yet", button: "Set…", spoken: "Set Password", opens: .set, showsDivider: false)
                }
            }
            SettingsFormSection("On This \(PlatformWords.device)") {
                SettingsToggleRow(
                    "Open notes with \(notes.deviceCheck.phrase)",
                    helpText: "Once you've typed the password here."
                        + (notes.deviceCheck == .passcode ? "" : " It asks for your \(PlatformWords.passcode) when that fails."),
                    isOn: Binding(get: { notes.keepsForDevice }, set: { opens in Task { await notes.setOpensWithDevice(opens) } })
                )
                if notes.keepsForDevice, notes.isUnlocked, !notes.opensWithDevice {
                    SettingsFormRow {
                        SettingsErrorLabel("This copy of Markneat can't use it here, so your notes need the password each time.")
                    }
                }
                SettingsFormRow(showsDivider: false) {
                    SettingsResponsiveControlRow("Lock notes after", helpText: PlatformWords.locksNotes, horizontalControlSizing: .intrinsic) {
                        SettingsMenuPicker(
                            "Lock notes after",
                            selection: Binding(get: { notes.timeout }, set: { notes.setTimeout($0) }),
                            options: PlatformWords.notesTimeouts,
                            label: \.title
                        )
                    }
                }
            }
        }
        .sheet(item: $form) { form in
            NotesPasswordSheet(form: form)
        }
    }

    private func passwordRow(
        _ title: String,
        helpText: String? = nil,
        button: String,
        spoken: String,
        opens purpose: NotesPasswordModel.Purpose,
        showsDivider: Bool = true
    ) -> some View {
        SettingsFormRow(showsDivider: showsDivider) {
            SettingsResponsiveControlRow(title, helpText: helpText, horizontalControlSizing: .hugging) {
                Button(button) { form = NotesPasswordModel(purpose, notes: notes) }
                    // Plain text by default on iPhone and iPad.
                    .buttonStyle(.bordered)
                    .accessibilityLabel(spoken)
            }
        }
    }
}
