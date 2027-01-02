import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// iCloud sync, where it stands and the choices only the person can make, the notes password, the version, and the licenses.
struct SettingsScreen: View {
    let iCloud: ICloudSyncModel

    var body: some View {
        List {
            Section("iCloud") {
                Toggle(
                    "Sync Workspaces",
                    isOn: Binding(get: { iCloud.syncsWorkspaces && iCloud.isAvailable }, set: { iCloud.setSyncsWorkspaces($0) })
                )
                .disabled(!iCloud.isAvailable)
                SyncStatusText(status: iCloud.status)
                ForEach(iCloud.issues, id: \.self) { issue in
                    Text(issue)
                        .foregroundStyle(.red)
                }
                Button("Sync Now") { iCloud.syncNow() }
                    .disabled(!canSyncNow)
            }
            if case .accountChanged = iCloud.status {
                Section("Another iCloud Account") {
                    Text(
                        "This watch's workspaces last synced with another iCloud account. Merge them into this one, or start fresh "
                            + "with only this account's: this watch's go to Recently Deleted."
                    )
                        .font(.footnote)
                    Button("Merge") { iCloud.resolveAccountChange(.merge) }
                    Button("Start Fresh", role: .destructive) { iCloud.resolveAccountChange(.startFresh) }
                }
            }
            ForEach(iCloud.deletionsAwaitingConfirmation) { workspace in
                Section("Deleted on Another Device") {
                    Text(
                        "Another device deleted “\(workspace.name)”. Move it to Recently Deleted here too, where you can restore it, "
                            + "or keep it on this watch, out of sync?"
                    )
                        .font(.footnote)
                    Button("Keep on This Watch") { iCloud.confirmDeletion(of: workspace.id, false) }
                    Button("Delete", role: .destructive) { iCloud.confirmDeletion(of: workspace.id, true) }
                }
            }
            let detached = iCloud.detachedWorkspaces
            if !detached.isEmpty {
                Section("Kept on This Watch") {
                    Text(
                        detached.count == 1
                            ? "Deleted on another device, or gone from iCloud, this workspace stays here and no longer syncs."
                            : "Deleted on another device, or gone from iCloud, these workspaces stay here and no longer sync."
                    )
                        .font(.footnote)
                    ForEach(detached) { workspace in
                        Button("Sync “\(workspace.name)” Again") { iCloud.syncAgain(workspace.id) }
                            .disabled(!iCloud.syncsWorkspaces)
                    }
                }
            }
            Section {
                NavigationLink(value: BrowserPlace.notesPassword) {
                    Label("Notes Password", systemImage: "lock")
                }
            }
            Section {
                LabeledContent("Version", value: Self.version)
                NavigationLink("Licenses", value: BrowserPlace.licenses)
            }
        }
        .navigationTitle("Settings")
    }

    private var canSyncNow: Bool {
        guard iCloud.isOn, iCloud.isAvailable else {
            return false
        }
        switch iCloud.status {
        case .syncing, .unavailable, .off, .accountChanged, .stopped:
            return false
        case .signedOut, .upToDate, .failed:
            return true
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
}

/// Where sync stands, in a line or two.
struct SyncStatusText: View {
    let status: SyncStatus

    var body: some View {
        switch status {
        case .unavailable:
            Text(SyncAvailability.unavailableReason)
                .foregroundStyle(.secondary)
        case .off:
            Text("Sync is off.")
                .foregroundStyle(.secondary)
        case .signedOut:
            Text("Sign in to iCloud to sync.")
                .foregroundStyle(.secondary)
        case .syncing:
            Text("Syncing…")
                .foregroundStyle(.secondary)
        case .upToDate(let date):
            Text("Synced \(date, format: Date.FormatStyle(date: .abbreviated, time: .shortened))")
                .foregroundStyle(.green)
        case .accountChanged:
            Text("Paused: a different iCloud account is signed in.")
                .foregroundStyle(.orange)
        case .stopped(.dataDeleted):
            Text("Markneat's iCloud data was deleted, so sync turned off. Turning it on uploads this watch's workspaces again.")
                .foregroundStyle(.red)
        case .stopped(.encryptionReset):
            Text("Your iCloud encrypted data was reset, so sync turned off. Turning it on uploads this watch's workspaces again.")
                .foregroundStyle(.red)
        case .failed(let reason):
            Text(reason)
                .foregroundStyle(.red)
        }
    }
}
