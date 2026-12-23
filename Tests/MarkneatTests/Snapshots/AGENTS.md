## Snapshot Tests

`Tests/AGENTS.md` owns test execution.

### Running

- **Use `./scripts/desktop/snapshots.sh`.** `record` runs with `RECORD_SNAPSHOTS=1` and then re-verifies; a record run alone proves nothing, because SnapshotTesting fails every test it records.

### Calling The Helpers

- **Keep stored baselines at 2x, and never re-record one only because a non-Retina host captured it at 1x.** The fallback normalizes the 2x reference in memory; `MARKNEAT_FORCE_FIXED_SCALE_SNAPSHOTS=true ./scripts/desktop/snapshots.sh verify` simulates such a host.
- **Fill fixture bitmaps with fixed, appearance-independent colors.** System colors are dynamic, so a dark-mode host bakes the dark variant into the bytes.
- **A passing `verify` is not proof the baseline is current** (`precision: 0.99` budgets 1% of pixels): for an intentional visible change, `record` the affected baselines and eyeball the new images.
- **Never define the accent in a test;** take `SnapshotAccent`, which `assertMacSnapshot` applies.
- **Pass `fieldFont` for a view whose `TextField` isn't body-sized,** or the field can take another font's height, in some full runs only.
- **Set `scrollerStyle = .overlay` on any scroll view a snapshot hosts whose content overflows.** CI has no trackpad, so legacy scroll bars narrow the content and move its wraps.

### Organizing Baselines

- Put new tests in `SnapshotTests+<Screen>.swift` companions that `extend SnapshotTests`, never in a new suite (`Tests/AGENTS.md`).
- **Moving a snapshot test between files changes its baseline lookup path** under `__Snapshots__/`; move or re-record the reference images to match.
- **Snapshot lists unselected where the screen allows.** A `List`'s native selection highlight does not survive an offscreen capture.
