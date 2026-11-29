## Sidebar Drag And Drop

These instructions cover `Sources/Markneat/Views/Sidebar/Drag/`, the sidebar's drag after Reqling's and the drags AppKit runs to and from it, and the row wiring that feeds them in `Sources/Markneat/Views/Sidebar/SidebarView+Rows.swift`, `Sources/Markneat/Views/Sidebar/SidebarView+RowClick.swift`, and `Sources/Markneat/Views/Sidebar/SidebarView+ListHost.swift`. `SidebarDragController` documents the lifecycle, and `SidebarDragTargeting.swift` the targets.

- **Rows take their own clicks.** Apply each row's `sidebarRowClick` before its `sidebarDragSource`, so the drag wraps the click; without that claim, the table's mouse tracking swallows the drag. Never bring back native click selection, `.onDrag`, `.draggable`, or `.dropDestination` on rows: after one drag, the table takes the next as a selection change.
- **Take drops from, and hand drags out to, Finder and other windows only in `SidebarDragMonitorView`** (`SidebarDragMonitor+Drops.swift`, `SidebarDragMonitor+DragOut.swift`), which AppKit finds by its registered types without hit-testing it, so clicks still reach the rows.
- **Step every row action and key handler aside while the list's own drag is under way** (`SidebarDragController.isIdle`), or the release that ends a drag acts on the row beneath it.
- **Keep all drag geometry in `.global`, and the overlay ignoring the safe area.** A space named outside the `List` can't reach its cell-hosted rows, and an inset overlay puts the monitor's points the search field's height off the rows'.
- **Keep row frames out of observed state**; they change on every layout pass.
- **Drive row clicks, drags, and AppKit's drops in tests through `SidebarDragController`** (`nativeDragMoved`, `nativeDragDropped`, `handOff`, `handOffEnded`). Synthesized mouse events never reach a `List` row, and tests can't run a real drag.
