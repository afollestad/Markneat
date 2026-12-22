import MarkneatAppCore
import MarkneatEditorCore

/// What every workspace window shares beside `AppServices` that needs the editor or a window, made once at launch by
/// each app.
@MainActor
package final class EditorServices {
    let printer: any DocumentPrinter
    /// The Format and Insert items leading both editors' context menus.
    let editorContextMenu: () -> [PlatformMenuItem]
    package let system: any WindowSystem

    package init(printer: any DocumentPrinter, editorContextMenu: @escaping () -> [PlatformMenuItem], system: any WindowSystem) {
        self.printer = printer
        self.editorContextMenu = editorContextMenu
        self.system = system
    }
}

extension AppServices {
    /// Opens locked images in what `store` shows, with the keys unlocked now, for the one app whose windows share it.
    package func openLockedImages(in store: ImageStore) {
        store.keys = noteKeys
        notes.onKeysChanged = { store.forgetSealed() }
    }
}
