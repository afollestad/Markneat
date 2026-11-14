#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<'USAGE'
Usage: ./scripts/benchmark.sh scroll [--size MB] [--fixture rich|code|paragraph|table] [--scenario NAME] [--frames]
       ./scripts/benchmark.sh source [--size MB]

Builds the benchmarks in release and runs one over a generated document (10 MB unless --size says otherwise), printing
a JSON report and writing it to .build/benchmarks/, then each of Markneat's performance targets the run was held to,
pass or FAIL, on standard error.

scroll opens the document from a file, then drives the rendered view through steady scrolling, a fling, Page Down,
jumps, ⌘↓ and ⌘↑ and outline entries, scrolling back up, a live resize, panel toggles, text size changes, appearance
changes, and typing, timing each frame through drawing and checking its layout against the frame before. --fixture code scrolls one long code block instead of a mix of blocks, --fixture paragraph one long paragraph, and --fixture table one table of 10,000 rows (whatever its size); --scenario runs
one scenario; --frames also saves every third frame as a PNG, and each scenario as a GIF. It exits 1 when any layout
artifact turns up.

source switches the document to source mode, jumps to its end, scrolls, and types.

Run it with nothing else busy: other work on the machine shows up as slow frames.
USAGE
}

case "${1:-}" in
  scroll|source)
    ;;
  -h|--help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac

# The build's summary goes to stderr, so stdout carries only the report.
run_filtered benchmark-build swift build -c release --product MarkneatBenchmarks >&2
bin=$(swift build -c release --product MarkneatBenchmarks --show-bin-path)
"$bin/MarkneatBenchmarks" "$@" --output "$repo_root/.build/benchmarks"
