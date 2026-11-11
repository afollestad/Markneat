## Snapshot Tests

These instructions cover `Tests/MarkneatTests/Snapshots/`: `SnapshotTests` and its `+Topic` companions, the `assertMacSnapshot()` helper, and the baselines under `__Snapshots__/`. `Tests/AGENTS.md` owns test execution.

**Keep a rule here only when the code that would violate it is not the code that documents it.** The helpers carry their own mechanism: `defaultPixelPrecision` holds the relaxed-precision defaults, `assertMacSnapshot` its window-backed render, `macSnapshotImage` renderer selection, and `hideBehindWindowMaterials` why sidebars render on the plain window background.

### Running

- **Use `./scripts/snapshots.sh`.** `record` runs with `RECORD_SNAPSHOTS=1` and then re-verifies; a record run alone proves nothing, because SnapshotTesting fails every test it records.
- **Record both appearances.** Every snapshot test captures a `light` and a `dark` baseline through `assertBothAppearances`; a new surface adds both.

### Calling The Helpers

- **Keep stored baselines at 2x, and never re-record one only because a non-Retina host captured it at 1x.** The fallback normalizes the 2x reference in memory; `MARKNEAT_FORCE_FIXED_SCALE_SNAPSHOTS=true ./scripts/snapshots.sh verify` simulates such a host.
- **Fill fixture bitmaps with fixed, appearance-independent colors.** System colors are dynamic, so a dark-mode host bakes the dark variant into the bytes.
- **A passing `verify` is not proof the baseline is current.** `precision: 0.99` budgets 1% of pixels; for an intentional visible change, `record` the affected baselines and eyeball the new images.
- **Pin the accent through `assertMacSnapshot`, never per test.** It applies `SnapshotAccent`, read from `Resources/Assets.xcassets/AccentColor.colorset`, so the crimson stays defined in one place.

### Organizing Baselines

- Put new tests in focused `SnapshotTests+<Screen>.swift` companions that `extend SnapshotTests`, never in a new suite: the base suite's `.serialized` trait is what keeps windows from rendering concurrently.
- **Moving a snapshot test between files changes its baseline lookup path** under `__Snapshots__/`; move or re-record the reference images to match.
- **Snapshot lists unselected where the screen allows.** A `List`'s native selection highlight does not survive an offscreen capture.
