## App Lifecycle And Root Layout

These instructions cover `Sources/Markneat/App/`: the entry point, the app delegate, and window scaffolding.

- Keep `NSApplicationDelegate` implementations on `@MainActor`.
- **Save before quitting in `applicationShouldTerminate`, replying through `.terminateLater`** once every session is flushed; work started in `applicationWillTerminate` behind a `Task` hop can outlive the process.
- **To reach the main actor from a callback not guaranteed to run there**, use `Task { @MainActor in ... }`, never `DispatchQueue.main.async` plus `MainActor.assumeIsolated`.
- **Keep root view `init`s free of observable reads.** A read there re-runs the whole root on every later write to that value.
- **Keep the window toolbar's background hidden.** Over a pane without a scroll view, macOS otherwise draws an opaque band that mismatches the content.
- **Keep the window title visible and set it with `navigationTitle`.** It names the open file, and the scene's title names the window to VoiceOver and the Window menu.
- **Let `WorkspaceRouter` open every workspace window.** Keep the `WindowGroup`'s suppressed launch window, empty external-event matching, and disabled restoration, and never reintroduce SwiftUI's New Window command: each opens a second window onto a workspace.
- **Keep demo mode (`Demo/`) debug-only and on `AppStorageProfile.demo()`.** Wrap every use outside `Demo/` in `#if DEBUG`, and never let a demo launch fall back to production storage: it would show, and could change, the developer's own workspaces.
- **Take every shortcut-bearing command from `MenuCommand` (`MenuCatalog.swift`)**, so each key equivalent shows on exactly one menu item. Keys views need for themselves (⌘⌫, Escape, ⇧Return, the arrows, alone or with the modifiers a text view moves and selects by, all but ⌥⌘) are never menu shortcuts: menus would take them from the text.
- **Send Format and Insert commands to the rendered view through `MenuCommand.sendToEditor` (`MenuCatalog+Editor.swift`), tagged by `EditorCommandTag`.** Its actions read only the sender's tag, so a tag built by hand applies another style.
- **Enable a menu item sent to the rendered view only on `WorkspaceWindowModel.takesEditorCommands`.** Enabled elsewhere, it and its shortcut do nothing.
- **Ask the view whether such an item would act (`MenuCommand.isValid(in:)`, `NSWindow.validates`) only while `MenuTracking.isTracking`.** Asked on every selection change, it reads the selection per keystroke.
