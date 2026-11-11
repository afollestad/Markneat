## MarkneatEditor

These instructions cover `Sources/MarkneatEditor/`: the virtualized block-list editing engine and its SwiftUI wrapper, plus `Events/LocalEventMonitors.swift`, which the whole app installs event monitors through.

- **Use TextKit 1 for every text view here.** TextKit 2 keeps layout for everything a view has shown, so keystroke latency and memory grow with every page scrolled.
- **Hold no app state.** The editor takes a document, a theme, and callbacks; workspaces, settings storage, and file sessions belong to the app or `MarkneatKit`.
- **Keep spacing and column constants in `EditorMetrics`**, in em where they are gaps, so the editor, export, and print stay in step with one source.
- **Run `./scripts/benchmark.sh scroll` at `--size 1`, `10`, and `100`, and `--fixture code`, after changing `List/` or `Blocks/`**, and keep every artifact count at zero; compare frame times with a run of `main` on the same Mac.
- **Mark anything AppKit or TextKit calls off the main thread `nonisolated`, reading only immutable state.** The target defaults to main-actor isolation, and a main-actor method invoked from TextKit's layout or a finder's background search traps at runtime.
