import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// iCloud sync: what syncs, where it stands, and the choices only the person can make, each shown only while it's open.
package struct ICloudSettingsPage: View {
    let model: ICloudSyncModel

    package init(model: ICloudSyncModel) {
        self.model = model
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
            SettingsFormSection("iCloud") {
                SettingsToggleRow(
                    "Sync iCloud workspaces",
                    helpText: Self.workspacesHelp,
                    isOn: Binding(get: { model.syncsWorkspaces && model.isAvailable }, set: { model.setSyncsWorkspaces($0) })
                )
                .disabled(!model.isAvailable)
                SettingsToggleRow(
                    "Sync settings",
                    helpText: PlatformWords.syncedSettings,
                    isOn: Binding(get: { model.syncsSettings && model.isAvailable }, set: { model.setSyncsSettings($0) })
                )
                .disabled(!model.isAvailable)
                SettingsFormRow {
                    SettingsResponsiveControlRow("Status") {
                        ICloudStatusView(status: model.status)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                ForEach(model.issues, id: \.self) { issue in
                    SettingsFormRow {
                        SettingsErrorLabel(issue)
                    }
                }
                SettingsFormRow(showsDivider: false) {
                    ICloudActions(model: model)
                }
            }
            if case .accountChanged = model.status {
                ICloudAccountChoice(model: model)
            }
            ForEach(model.deletionsAwaitingConfirmation) { workspace in
                ICloudDeletionChoice(model: model, workspace: workspace)
            }
            let detached = model.detachedWorkspaces
            if !detached.isEmpty {
                ICloudKeptWorkspaces(model: model, workspaces: detached)
            }
            if let expiry = model.profileExpiryWarning {
                SettingsFormSection("This Copy of Markneat") {
                    SettingsFormRow(showsDivider: false) {
                        SettingsErrorLabel(Self.expiryMessage(expiry))
                    }
                }
            }
        }
    }

    private static let workspacesHelp = "Every iCloud workspace's notes, folders, and images. What's in the notes you lock is end-to-end "
        + "encrypted, and with Advanced Data Protection on for iCloud, so is everything that isn't shared. "
        + "Folders opened from elsewhere on your \(PlatformWords.device) stay on it."

    static func expiryMessage(_ date: Date) -> String {
        "This copy of Markneat stops opening after \(date.formatted(date: .abbreviated, time: .omitted)), when its iCloud "
            + "permission expires. Update Markneat before then."
    }
}

/// Secondary actions, outside the toggles' labels.
private struct ICloudActions: View {
    let model: ICloudSyncModel

    var body: some View {
        HStack(spacing: 8) {
            if PlatformWords.opensICloudSettings {
                Button("Open iCloud Settings…") { model.openICloudSettings() }
                    .help("Where you sign in to iCloud, or delete Markneat's data from it")
            }
            if PlatformWords.showsAppFolders, model.backupDirectory != nil {
                Button("Show Backup in Finder") { model.showBackup() }
                    .help("The copy of your iCloud workspaces made before this device first synced, kept for 30 days")
            }
            Spacer(minLength: 0)
            Button("Sync Now") { model.syncNow() }
                .disabled(!canSyncNow)
        }
    }

    private var canSyncNow: Bool {
        guard model.isOn, model.isAvailable else {
            return false
        }
        switch model.status {
        case .syncing, .unavailable, .off, .accountChanged, .stopped:
            return false
        case .signedOut, .upToDate, .failed:
            return true
        }
    }
}

private struct ICloudStatusView: View {
    let status: SyncStatus

    var body: some View {
        switch status {
        case .unavailable:
            Text(SyncAvailability.unavailableReason)
                .foregroundStyle(.secondary)
        case .off:
            Text("Off")
                .foregroundStyle(.secondary)
        case .signedOut:
            Text("Sign in to iCloud to sync.")
                .foregroundStyle(.secondary)
        case .syncing:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Syncing…")
                    .foregroundStyle(.secondary)
            }
        case .upToDate(let date):
            Label {
                Text("Synced \(date, format: Date.FormatStyle(date: .abbreviated, time: .shortened))")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            .foregroundStyle(.green)
        case .accountChanged:
            Text("Paused: a different iCloud account is signed in.")
                .foregroundStyle(.orange)
        case .stopped(.dataDeleted):
            SettingsErrorLabel("Markneat's iCloud data was deleted, so sync turned off. Turning it on uploads this device's workspaces again.")
        case .stopped(.encryptionReset):
            SettingsErrorLabel("Your iCloud encrypted data was reset, so sync turned off. Turning it on uploads this device's workspaces again.")
        case .failed(let message):
            SettingsErrorLabel(message)
        }
    }
}

/// What becomes of this Mac's workspaces in an iCloud account other than the one they last synced with.
private struct ICloudAccountChoice: View {
    let model: ICloudSyncModel

    var body: some View {
        SettingsFormSection("Another iCloud Account") {
            SettingsFormRow {
                Text(Self.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsFormRow(showsDivider: false) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Start Fresh") { model.resolveAccountChange(.startFresh) }
                        .help("Moves this device's workspaces to \(PlatformWords.trash), keeping a backup for 30 days, and downloads this account's")
                    Button("Merge") { model.resolveAccountChange(.merge) }
                        .help("Syncs this device's workspaces into this account, with what it already holds")
                }
            }
        }
    }

    static let explanation = "This device's iCloud workspaces last synced with another iCloud account. Merge them into this "
        + "one, or start fresh with only this account's: this device's go to \(PlatformWords.trash)"
        + (PlatformWords.showsAppFolders ? ", and a backup of them stays in Settings for 30 days." : ".")
}

/// The workspaces that stay on this Mac and no longer sync, each of which can sync again.
private struct ICloudKeptWorkspaces: View {
    let model: ICloudSyncModel
    let workspaces: [InternalWorkspace]

    static func explanation(count: Int) -> String {
        count == 1
            ? "This workspace stays on this device and no longer syncs: it was deleted on another device, or it disappeared from "
                + "iCloud. Sync Again syncs it again, merging it with what iCloud holds of it."
            : "These workspaces stay on this device and no longer sync: they were deleted on another device, or they disappeared "
                + "from iCloud. Sync Again syncs one again, merging it with what iCloud holds of it."
    }

    var body: some View {
        SettingsFormSection("Kept on This Device") {
            SettingsFormRow {
                Text(Self.explanation(count: workspaces.count))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(workspaces) { workspace in
                SettingsFormRow(showsDivider: workspace.id != workspaces.last?.id) {
                    SettingsResponsiveControlRow(workspace.name, horizontalControlSizing: .intrinsic) {
                        Button("Sync Again") { model.syncAgain(workspace.id) }
                            .disabled(!model.syncsWorkspaces)
                            .help("Syncs “\(workspace.name)” to your other devices again")
                            .accessibilityLabel("Sync Again, \(workspace.name)")
                    }
                }
            }
        }
    }
}

/// Whether a workspace another Mac deleted goes to the Trash here too.
private struct ICloudDeletionChoice: View {
    let model: ICloudSyncModel
    let workspace: InternalWorkspace

    static func explanation(_ name: String) -> String {
        "Another device deleted “\(name)”. Move it to \(PlatformWords.trash) here too, \(PlatformWords.putBackHint), or keep it on this "
            + "device, out of sync?"
    }

    var body: some View {
        SettingsFormSection("Deleted on Another Device") {
            SettingsFormRow {
                Text(Self.explanation(workspace.name))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsFormRow(showsDivider: false) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Keep on This Device") { model.confirmDeletion(of: workspace.id, false) }
                    Button(PlatformWords.trashAction, role: .destructive) { model.confirmDeletion(of: workspace.id, true) }
                }
            }
        }
    }
}
