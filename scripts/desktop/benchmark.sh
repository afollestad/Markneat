#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"

synopsis() {
  cat <<'USAGE'
Usage: ./scripts/desktop/benchmark.sh scroll [--size MB] [--fixture rich|code|paragraph|table] [--scenario NAME] [--frames]
       ./scripts/desktop/benchmark.sh source [--size MB]
       ./scripts/desktop/benchmark.sh edit [--size MB] [--scenario NAME]
USAGE
}

usage() {
  synopsis
  cat <<'USAGE'

Builds the benchmarks in release and runs one over a generated document (10 MB unless --size says otherwise), writing
a JSON report to .build/benchmarks/ and printing each of Markneat's performance targets the run missed, then how many
it met and where the report is. It exits 1 when any target fails, and warns when the run was on battery, in Low Power
Mode, or with the display asleep, which slow frames whatever the code does.

scroll opens the document from a file, then drives the rendered view through steady scrolling, a fling, Page Down,
jumps, ⌘↓ and ⌘↑ and outline entries, scrolling back up, a live resize, panel toggles, text size changes, appearance
changes, and typing, timing each frame through drawing and checking its layout against the frame before. --fixture
code scrolls one long code block instead of a mix of blocks, --fixture paragraph one long paragraph, and --fixture
table one table of 10,000 rows (whatever its size); --scenario runs one scenario; --frames also saves every third
frame as a PNG, and each scenario as a GIF, and skips the memory target, which the saved frames' bitmaps would count
against.

source switches the document to source mode, jumps to its end, scrolls, types, and jumps to its end again after a
keystroke at the top, then asks every Format and Insert item whether it can act, with a caret and after ⌘A, and times
⌘A then Bold, its Undo, and ⌘A then Paragraph.

edit times keystrokes and commands whose cost grows with a block or the document, each on a document made for it:
Return in a 40,000-item numbered list and in an outline under one bullet, cutting a numbered and a bulleted list in
two and joining them, typing in a 250 KB paragraph, ⌘A then Paragraph, Bold, or Copy over the rich fixture
(--size), Replace All over 100,000 matches and over 2,000 link definitions, typing in a link definition above
100,000 paragraphs, typing in a footnote's label, in a footnote's body, and references to footnotes, saving each list
and a paragraph of 2,000 styled spans, a key typed after the numbered list's save, the first key in a 10 MB paragraph,
the keys after it and the one after its save, saving the rich fixture opened on a divider, Code Block on a paragraph of
6,000 lines and Paragraph on a code block of 3,000, a block dragged by its handle down the whole document, typing in a
table column's widest cell, and pasting 4,000 paragraphs into a cell; --scenario runs one.

Scenario names: `scenarioNames` in Sources/MarkneatBenchmarks/ScrollBenchmark+Scenarios.swift and EditBenchmark.swift.

Run it with nothing else busy: other work on the machine shows up as slow frames.
USAGE
}

case "${1:-}" in
  scroll|source|edit)
    ;;
  -h|--help)
    usage
    exit 0
    ;;
  *)
    synopsis >&2
    echo "--help says what each runs." >&2
    exit 1
    ;;
esac

# What the build says of a failure or a warning goes to stderr, so stdout carries only the run's result.
xcsift_flags+=(-q)
run_filtered benchmark-build swift build -c release --product MarkneatBenchmarks >&2
bin=$(swift build -c release --product MarkneatBenchmarks --show-bin-path)

# AppKit draws at a crawl while the display sleeps, which reads as slow frames. `caffeinate` holds the display and the
# machine awake, as `test.sh` does.
keep_awake=()
if command -v caffeinate >/dev/null 2>&1; then
  keep_awake=(caffeinate -d -i)
fi
${keep_awake[@]+"${keep_awake[@]}"} "$bin/MarkneatBenchmarks" "$@" --output "$repo_root/.build/benchmarks"
