## Sidebar Drag And Drop

These instructions cover `Sources/Markneat/Views/Sidebar/Drag/`, the sidebar's drag after Reqling's, and the row wiring that feeds it in `Sources/Markneat/Views/Sidebar/SidebarView+Rows.swift`, `SidebarView+RowClick.swift`, and `SidebarView+ListHost.swift`. `SidebarDragController` documents the lifecycle, and `SidebarDragTargeting.swift` the targets.

- **Rows take their own clicks.** Apply each row's `sidebarRowClick` before its `sidebarDragSource`, so the drag wraps the click; without that claim, the table's mouse tracking swallows the drag. Never bring back native click selection, `.onDrag`, `.draggable`, or `.dropDestination` on rows: after one drag, the table takes the next as a selection change.
- **Step every row action and key handler aside while a drag is under way** (`SidebarDragController.isIdle`), or the release that ends a drag acts on the row beneath it.
- **Keep all drag geometry in `.global`, and the overlay ignoring the safe area.** A space named outside the `List` can't reach its cell-hosted rows, and an inset overlay puts the monitor's points the search field's height off the rows'.
- **Keep row frames out of observed state**; they change on every layout pass.
- **Drive row clicks and drags in tests through `SidebarDragController`.** Synthesized mouse events never reach a `List` row.
