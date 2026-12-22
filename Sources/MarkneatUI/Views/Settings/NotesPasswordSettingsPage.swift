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
                SettingsFormRow(showsDivider: false) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { passwordButtons }
                        VStack(alignment: .leading, spacing: 16) { passwordButtons }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                            options: NotesTimeout.allCases,
                            label: Self.title
                        )
                    }
                }
            }
        }
        .sheet(item: $form) { form in
            NotesPasswordSheet(form: form)
        }
    }

    @ViewBuilder private var passwordButtons: some View {
        if notes.hasPassword {
            Button("Change Password…") { form = NotesPasswordModel(.change, notes: notes) }
            Button("Forgot Password…") { form = NotesPasswordModel(.reset, notes: notes) }
        } else {
            Button("Set Password…") { form = NotesPasswordModel(.set, notes: notes) }
        }
    }

    private static func title(_ timeout: NotesTimeout) -> String {
        switch timeout {
        case .oneMinute: "1 minute"
        case .fiveMinutes: "5 minutes"
        case .fifteenMinutes: "15 minutes"
        case .oneHour: "1 hour"
        case .never: "Never"
        }
    }
}
