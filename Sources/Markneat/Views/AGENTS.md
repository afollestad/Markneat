## Shared Views

- `Sources/MarkneatUI/Views/AGENTS.md` holds the SwiftUI rules that bind the views here too.

## Render Cost

- **Never use `ViewThatFits` in a window's root layout.** The root hosting view recomputes the window's minimum size on every frame of a resize, and `ViewThatFits` re-measures every candidate each time.
- **Show rows that grow with a file's size in an AppKit table (`Workspace/WorkspaceWindow+OutlineTable.swift`), or cap them; never in a bare SwiftUI `List`,** which diffs every row as its data changes and runs out of memory.

## Focus And Keyboard

- Attach modifier-key shortcuts with `.keyboardShortcut()` on buttons that stay in the window hierarchy, or register them from the scene with `.commands`. Never bury a shortcut-bearing button in a conditionally rendered branch.

## Sidebar

- **Never bring back native click selection, `.onDrag`, `.draggable`, or `.dropDestination` on sidebar rows:** after one drag, the table takes the next as a selection change.
- **Gate drags, drops, and folder keys on `WorkspaceWindowModel.showsTree`, never `searchQuery.isEmpty`:** the tag filter's flat list has no folders to drop into or select.
- **Step every row action and key handler aside while the list's own drag is under way** (`SidebarDragController.isIdle`), or the release that ends a drag acts on the row beneath it.
- **Call `sidebarRowPreview?.dismiss()` before any sidebar monitor consumes a press, scroll, or key:** local monitors run in no set order, so the hover popover's own may never see it.
