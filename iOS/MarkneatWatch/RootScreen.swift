import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// The iCloud workspaces this watch keeps and how sync stands.
struct RootScreen: View {
    let services: AppServices
    let system: WatchSystem
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                Section("Workspaces") {
                    ForEach(services.workspaces.workspaces) { workspace in
                        Text(workspace.name)
                    }
                }
                Section("iCloud") {
                    Text(Self.describe(services.iCloud.status))
                        .foregroundStyle(.secondary)
                    Button("Sync Now") {
                        services.iCloud.syncNow()
                    }
                    .disabled(!services.iCloud.isOn)
                }
            }
            .navigationTitle("Markneat")
        }
        // A sheet rather than an alert: SwiftUI replaces a sheet as its item changes, but drops an alert presented while
        // the one before is still going away, as the next question in a queue would be.
        .sheet(item: Binding(get: { system.question }, set: { _ in })) { question in
            QuestionSheet(question: question) { system.answer(question, with: $0) }
        }
        .onChange(of: system.link) {
            if let link = system.link {
                system.link = nil
                openURL(link)
            }
        }
    }

    private static func describe(_ status: SyncStatus) -> String {
        switch status {
        case .unavailable: "iCloud isn't available to this build."
        case .off: "Sync is off."
        case .signedOut: "Sign in to iCloud on your iPhone to sync."
        case .syncing: "Syncing…"
        case .upToDate: "Up to date."
        case .accountChanged: "A different iCloud account is signed in."
        case .stopped: "Sync stopped."
        case .failed(let reason): reason
        }
    }
}
