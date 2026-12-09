## SwiftUI View Composition

- Prefer extracted `View` types over `some View` extension properties.
- **Every icon-only interactive control needs `.help(...)` and an `.accessibilityLabel`.** Without visible text, the tooltip is the only discoverable name for sighted users and the label the only one for VoiceOver.
- **Define every custom color for both light and dark appearances.** Use asset-catalog colors, semantic system colors, or an explicit per-`ColorScheme` palette.
- **Draw the accent from the `appAccent` environment value, never `Color.accentColor` or `NSColor.controlAccentColor`,** which render the system blue in tests.
- **Never hold a setting in `@AppStorage` or `UserDefaults`:** write it through `SettingsStore.update`, which stamps each changed field for iCloud sync.
- **Keep `body` off the compiler's type-check budget.** Lift long modifier groups (presentation modifiers, observers) into `func …<Content: View>(_ content: Content) -> some View` helpers, keeping chain order identical.

## Render Cost

- **Never use `ViewThatFits` in a window's root layout.** The root hosting view recomputes the window's minimum size on every frame of a resize, and `ViewThatFits` re-measures every candidate each time.
- **Hoist every view-model read above a `GeometryReader`.** Its closure re-runs on each geometry change.
- **Give list rows an `Equatable` conformance that excludes their closures**, so a parent that re-renders doesn't rebuild every row.
- **Show rows that grow with a file's size in an AppKit table (`Workspace/WorkspaceWindow+OutlineTable.swift`), or cap them; never in a bare SwiftUI `List`,** which diffs every row as its data changes and runs out of memory.
- **Present a window root's sheet from a model `Bool` (`showsExportProgress`), never `value != nil` of a property that changes while it shows.** The root would redraw at every change, such as each progress step.

## Focus And Keyboard

- Attach modifier-key shortcuts with `.keyboardShortcut()` on buttons that stay in the window hierarchy, or register them from the scene with `.commands`. Never bury a shortcut-bearing button in a conditionally rendered branch.

## Sidebar

- **Never bring back native click selection, `.onDrag`, `.draggable`, or `.dropDestination` on sidebar rows:** after one drag, the table takes the next as a selection change.
- **Gate drags, drops, and folder keys on `WorkspaceWindowModel.showsTree`, never `searchQuery.isEmpty`:** the tag filter's flat list has no folders to drop into or select.
- **Step every row action and key handler aside while the list's own drag is under way** (`SidebarDragController.isIdle`), or the release that ends a drag acts on the row beneath it.
- **Call `sidebarRowPreview?.dismiss()` before any sidebar monitor consumes a press, scroll, or key:** local monitors run in no set order, so the hover popover's own may never see it.
