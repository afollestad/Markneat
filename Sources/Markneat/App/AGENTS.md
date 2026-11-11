## App Lifecycle And Root Layout

These instructions cover `Sources/Markneat/App/`: the entry point, the app delegate, and window scaffolding.

- Keep `NSApplicationDelegate` implementations on `@MainActor`.
- **Finish shutdown work synchronously.** Teardown that must complete before exit (pending autosaves, file watchers) runs on the main actor inside `applicationWillTerminate`, never behind a `Task` hop the process can outlive.
- **To reach the main actor from a callback not guaranteed to run there**, use `Task { @MainActor in ... }`, never `DispatchQueue.main.async` plus `MainActor.assumeIsolated`.
- **Keep root view `init`s free of observable reads.** A read there re-runs the whole root on every later write to that value.
- **Keep the window toolbar's background hidden.** Over a pane without a scroll view, macOS otherwise draws an opaque band that mismatches the content.
- **Keep the window title visible and set it with `navigationTitle`.** It names the open file, and the scene's title names the window to VoiceOver and the Window menu.
- **Never reintroduce SwiftUI's New Window command or system window restoration.** Both open the default workspace again, and Markneat restores its own windows.
