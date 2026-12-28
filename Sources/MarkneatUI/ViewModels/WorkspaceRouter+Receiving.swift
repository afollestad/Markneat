import MarkneatAppCore
import MarkneatKit

extension WorkspaceRouter {
    /// Opens the note a share link the person followed names, once they say where it goes (`ICloudSyncModel.receive`),
    /// suggesting the workspace of the window in front.
    package func receive(_ invitation: ShareInvitation, system: any WindowSystem) async {
        // The window in front once a launch's sync connects, which the question waits for.
        await services.iCloud.starting?.value
        let windows = services.windows
        let front = windows.windowModels.first { $0.isActive && windows.platformWindow(of: $0)?.isFront == true }
        let suggested: WorkspaceID? = if case .internal(let id) = front?.workspace { id } else { nil }
        let window = front.flatMap(windows.platformWindow(of:))
        if let url = await services.iCloud.receive(invitation, suggesting: suggested, in: window, system: system) {
            open([url])
        }
    }
}
