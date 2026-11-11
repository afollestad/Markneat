import MarkneatKit
import SwiftUI

@main
struct MarkneatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Markneat reopens its own window set, so the system's restoration (off by default after ⌘Q anyway) stays out
        // of the way and can't add a second copy of a workspace window.
        WindowGroup(for: WorkspaceRef.self) { $workspace in
            WorkspaceWindow(workspace: workspace)
        } defaultValue: {
            .internal(.notes)
        }
        .defaultSize(width: 1100, height: 760)
        .restorationBehavior(.disabled)
        .commands {
            // Drops SwiftUI's New Window, which would open another window onto the default workspace.
            CommandGroup(replacing: .newItem) {}
        }
    }
}
