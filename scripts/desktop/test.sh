#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"

# Each filter is a `swift test --filter` pattern, such as `MarkneatKitTests` or `MarkneatTests.SnapshotTests`.
filters=()
for arg in "$@"; do
  case "$arg" in
    --no-xcsift)
      use_xcsift=false
      ;;
    -h|--help)
      echo "usage: $0 [--no-xcsift] [filter ...]"
      exit 0
      ;;
    *)
      filters+=(--filter "$arg")
      ;;
  esac
done

export SNAPSHOT_ARTIFACTS="${SNAPSHOT_ARTIFACTS:-$repo_root/.build/snapshot-failures}"
mkdir -p "$SNAPSHOT_ARTIFACTS"

# AppKit drives animations and scrolling from display-link ticks, which stop while the display sleeps, so a run that
# outlasts the display-sleep timer can fail UI tests spuriously. `caffeinate` holds the display and the machine awake.
keep_awake=()
if command -v caffeinate >/dev/null 2>&1; then
  keep_awake=(caffeinate -d -i)
fi

# The scripts' own Python tests, the release scripts' included, run with a full test run, not a filtered one. What they
# print shows only when one fails.
if [ ${#filters[@]} -eq 0 ]; then
  mkdir -p "$logs_dir"
  python_log="$logs_dir/python-tests.log"
  if ! { python3 -I scripts/lib/provisioning_profile_tests.py &&
    python3 -I -m unittest discover -s scripts/ci -p '*_tests.py'; } >"$python_log" 2>&1; then
    cat "$python_log" >&2
    echo "The scripts' Python tests failed (above, and in .build/logs/python-tests.log)." >&2
    exit 1
  fi
  echo "python_tests: $(awk '/^Ran [0-9]+ tests? / { total += $2 } END { print total + 0 }' "$python_log") passed"
fi

# In CI, an event stream per test product lets `scripts/ci/show-unfinished-tests.py` say where a stalled run stopped,
# and check below that none ended early; it looks for `test-events.jsonl` in the logs folder, which an earlier run's
# must not stand in for. Not version 0, which drops warning issues from the console too.
event_stream=()
if [ "${CI:-false}" = true ]; then
  rm -f "$logs_dir/test-events.jsonl"
  event_stream=(--event-stream-output-path "$logs_dir/test-events.jsonl" --event-stream-version 6.3)
fi

run_filtered test ${keep_awake[@]+"${keep_awake[@]}"} swift test ${filters[@]+"${filters[@]}"} \
  ${event_stream[@]+"${event_stream[@]}"}

# xcsift counts no skips, so a test whose `.enabled(if:)` fails on this Mac would pass quietly: list them, a line per
# reason. Byte for byte (`LC_ALL=C`): in a UTF-8 locale macOS awk stops at an invalid byte, which would end a passing run
# here.
skipped=$(LC_ALL=C awk '
  /^➜ (Suite|Test) .* skipped/ {
    name = $0
    sub(/^➜ (Suite|Test) /, "", name)
    reason = "no reason given"
    if (match(name, / skipped: /)) {
      reason = substr(name, RSTART + RLENGTH)
      name = substr(name, 1, RSTART - 1)
    } else {
      sub(/ skipped.*$/, "", name)
    }
    names[reason] = (reason in names) ? names[reason] ", " name : name
  }
  END { for (reason in names) print "  " reason ": " names[reason] }
' "$logs_dir/test.log" | LC_ALL=C sort)
if [ -n "$skipped" ]; then
  echo "skipped:"
  echo "$skipped"
fi

# A test process whose main run loop is stopped under a window test goes on (`Tests/MarkneatTestSupport/MainRunLoop.swift`),
# where it once ended there and then, quietly: list the stops, which a passing run shows nowhere else, by the prefix it
# logs them with (`MainRunLoop.logPrefix`).
stops=$(LC_ALL=C awk 'match($0, /MainRunLoop: /) { print "  " substr($0, RSTART + RLENGTH) }' "$logs_dir/test.log")
if [ -n "$stops" ]; then
  echo "main run loop stops:"
  echo "$stops"
fi

# Any warning fails the run, compiler warnings and runtime issues alike. The gate reads xcsift's `warnings` count, so it
# needs xcsift; the test command's exit status stays the authority on test failures.
if [ -f "$logs_dir/test.toon" ]; then
  warning_count=$(awk '/^ *warnings: [0-9]+/ { print $2; exit }' "$logs_dir/test.toon")
  if [ "${warning_count:-0}" -gt 0 ]; then
    echo "Tests emitted warnings; fix them (see warnings[] above)." >&2
    exit 1
  fi
  # A test that started and never finished means the test process ended early, and its exit status can still be 0.
  unreported_count=$(awk '/^ *unreported_tests: [0-9]+/ { print $2; exit }' "$logs_dir/test.toon")
  if [ "${unreported_count:-0}" -gt 0 ]; then
    echo "Tests started without finishing; the test process ended early (see $logs_dir/test.log)." >&2
    exit 1
  fi
fi

# A test process can end partway with `swift test` still exiting 0 and the process's console output lost, which xcsift
# then misses; the event stream records every test and every test product's run that started.
if [ "${CI:-false}" = true ] && ! python3 -I scripts/ci/show-unfinished-tests.py --logs "$logs_dir" --check; then
  echo "The test event stream shows a test process ended early, or couldn't be read (see above)." >&2
  exit 1
fi
