import SwiftUI

@main
struct MarkneatMobileApp: App {
    var body: some Scene {
        WindowGroup {
            if let mobile = MobileServices.shared {
                WorkspaceScreen(workspace: .internal(mobile.services.workspaces.lastUsedID), services: mobile.services)
            }
        }
    }
}
