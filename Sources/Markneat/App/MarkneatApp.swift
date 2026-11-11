import MarkneatKit
import SwiftUI

@main
struct MarkneatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Markneat opens and restores its own windows (`WorkspaceRouter`): SwiftUI shows none at launch, routes no
        // external event to a new window, and restores nothing, any of which would add a second window onto a workspace.
        WindowGroup(for: WorkspaceRef.self) { $workspace in
            if let workspace {
                WorkspaceWindow(workspace: workspace, services: .shared)
            }
        }
        .defaultSize(width: 1100, height: 760)
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
        .restorationBehavior(.disabled)
        .commands {
            MarkneatCommands(services: .shared)
        }
    }
}
