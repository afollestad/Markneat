import Foundation
import MarkneatKit

/// Images from the web in the open file, which load only once the person allows them for that file: a page can tell
/// when an image of its loads, so showing one tells its site the file was opened.
extension WorkspaceWindowModel {
    var allowsRemoteImages: Bool {
        document?.allowsRemoteImages ?? false
    }

    /// Loads the open file's web images, now and whenever it opens again.
    func allowRemoteImages() {
        guard let openFile else {
            return
        }
        services.workspaceState.allowRemoteImages(openFile, in: workspace)
        document?.allowsRemoteImages = true
    }
}
