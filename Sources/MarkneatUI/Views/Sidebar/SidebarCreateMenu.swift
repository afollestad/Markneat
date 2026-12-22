import MarkneatKit
import SwiftUI

/// New File, New Locked Note, and New Folder, in `folder`.
package struct SidebarCreateMenu: View {
    let folder: String
    let model: WorkspaceWindowModel

    package init(folder: String, model: WorkspaceWindowModel) {
        self.folder = folder
        self.model = model
    }

    package var body: some View {
        Button(MenuCommand.newFile.title) { Task { await model.newFile(in: folder) } }
        Button(MenuCommand.newLockedNote.title) { Task { await model.newFile(in: folder, isLocked: true) } }
        Button(MenuCommand.newFolder.title) { Task { await model.newFolder(in: folder) } }
    }
}
