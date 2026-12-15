## App Lifecycle And Root Layout

- **To reach the main actor from a callback not guaranteed to run there**, use `Task { @MainActor in ... }`, never `DispatchQueue.main.async` plus `MainActor.assumeIsolated`.
- **Keep root view `init`s free of observable reads.** A read there re-runs the whole root on every later write to that value.
- **Let `WorkspaceRouter` open every workspace window, and never reintroduce SwiftUI's New Window command:** it opens a second window onto a workspace.
- **Take every shortcut-bearing command from `MenuCommand` (`Sources/MarkneatUI/MenuCatalog.swift`)**, so each key equivalent belongs to one menu bar item; only context menus, the toolbar's menus, and Settings' Back and Forward (Outdent's and Indent's ⌘[ and ⌘], which the key window sees first and which never apply there) repeat it. Never give a menu a key views need for themselves (⌘⌫, Escape, ⇧Return, the arrows alone or with a text view's modifiers, all but ⌥⌘): menus would take it from the text.
- **Send Format and Insert commands to the editors through `MenuCommand.sendToEditor` (`MenuCatalog+Editor.swift`), tagged by `EditorCommandTag`:** its actions read only the sender's tag, so one built by hand applies another style.
- **Enable a menu item sent to an editor only on `WorkspaceWindowModel.takes(_:)` (`takesRenderedCommands` for Format ▸ Table), and ask the editor whether it would act (`MenuCommand.isValid(in:)`) only while `MenuTracking.isTracking`,** or it reads the selection per keystroke.
