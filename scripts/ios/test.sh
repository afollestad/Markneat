#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"

# Each filter is an `-only-testing` identifier under the test target, such as `SnapshotTests` or
# `SnapshotTests/workspaceFiles()`.
only_testing=()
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
      only_testing+=("-only-testing:MarkneatMobileTests/$arg")
      ;;
  esac
done

generate_ios_project

# In CI, the runner has slowed to a crawl once the simulators booted, with nothing in the logs naming the cause, so
# sample its load and top processes into a log the workflow uploads.
if [ "${CI:-false}" = true ]; then
  mkdir -p "$logs_dir"
  resources_log="$logs_dir/ios-resources.log"
  : >"$resources_log"
  (
    set +e
    # A step timeout kills this script without running its EXIT trap.
    while kill -0 $$ 2>/dev/null; do
      {
        date -u +%H:%M:%S
        top -l 1 -n 0 | grep -E '^(Load Avg|CPU usage|PhysMem|VM):'
        echo "by CPU:"
        ps -Ao pid,pcpu,rss,etime,comm -r | sed -n '2,11p' | sed -E 's#^( *[0-9]+ +[0-9.]+ +[0-9]+ +[0-9:-]+ ).*/#\1#'
        echo "by memory:"
        ps -Ao pid,pcpu,rss,etime,comm -m | sed -n '2,6p' | sed -E 's#^( *[0-9]+ +[0-9.]+ +[0-9]+ +[0-9:-]+ ).*/#\1#'
        echo
      } >>"$resources_log" 2>&1
      sleep 30
    done
  ) </dev/null >/dev/null 2>&1 &
  resources_sampler=$!
  trap 'kill "$resources_sampler" 2>/dev/null || true' EXIT
fi

iphone=$(ios_simulator iphone test)
ipad=$(ios_simulator ipad test)
# One at a time, fully up before xcodebuild launches the runner: CI lost the runner ("Lost pending connection to the test
# runner before launch") when xcodebuild booted both fresh simulators at once.
mkdir -p "$logs_dir"
boot_log="$logs_dir/ios-boot.log"
: >"$boot_log"

# Runs a command with its output in the boot log, failing it after $1 seconds. CI's CoreSimulator has sat silent for
# minutes before failing a boot; failing it long before the step timeout leaves a runner that can still upload logs.
with_deadline() {
  local seconds=$1 start=$SECONDS pid
  shift
  "$@" >>"$boot_log" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ $((SECONDS - start)) -ge "$seconds" ]; then
      echo "Gave up on \`$*\` after ${seconds}s" >>"$boot_log"
      pkill -P "$pid" 2>/dev/null || true
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 1
    fi
    sleep 1
  done
  wait "$pid"
}

for udid in "$iphone" "$ipad"; do
  # Written before booting: `bootstatus` buffers its own lines, which a killed step never writes.
  echo "Booting $udid" >>"$boot_log"
  with_deadline 300 xcrun simctl bootstatus "$udid" -b || {
    echo "Retrying $udid" >>"$boot_log"
    with_deadline 60 xcrun simctl shutdown "$udid" || true
    with_deadline 300 xcrun simctl bootstatus "$udid" -b
  } || {
    echo "error: simulator $udid didn't boot:" >&2
    cat "$boot_log" >&2
    exit 1
  }
done

# xcodebuild hands `TEST_RUNNER_`-prefixed variables to the test process without the prefix.
export TEST_RUNNER_SNAPSHOT_ARTIFACTS="${SNAPSHOT_ARTIFACTS:-$repo_root/.build/ios-snapshot-failures}"
export TEST_RUNNER_RECORD_SNAPSHOTS="${RECORD_SNAPSHOTS:-}"
mkdir -p "$TEST_RUNNER_SNAPSHOT_ARTIFACTS"

results="$logs_dir/ios-test.xcresult"
rm -rf "$results"
status=0
run_filtered ios-test xcodebuild test -project "$ios_project" -scheme "$ios_scheme" \
  -destination "id=$iphone" -destination "id=$ipad" -derivedDataPath "$ios_derived_data" \
  -resultBundlePath "$results" ${only_testing[@]+"${only_testing[@]}"} || status=$?

# The result bundle counts what xcsift doesn't: a run with no tests or a skipped one, which would otherwise pass quietly,
# and SwiftUI's runtime issues.
if [ -d "$results" ]; then
  summary=$(xcrun xcresulttool get test-results summary --path "$results" --compact)
  read -r total skipped runtime_issues < <(python3 -I -c '
import json, sys
summary = json.loads(sys.argv[1])
print(summary.get("totalTestCount", 0), summary.get("skippedTests", 0), len(summary.get("runtimeWarnings", [])))
' "$summary")
  echo "ios_tests: $total, each on 2 simulators; $skipped skipped, $runtime_issues runtime issues"
  if [ "$status" -eq 0 ] && [ "$total" -eq 0 ]; then
    echo "No tests ran; check the filters." >&2
    exit 1
  fi
  if [ "$status" -eq 0 ] && [ "$skipped" -gt 0 ]; then
    echo "Tests were skipped; every test runs on both simulators (see $results)." >&2
    exit 1
  fi
  if [ "$status" -eq 0 ] && [ "$runtime_issues" -gt 0 ]; then
    echo "Tests raised runtime issues; fix them (xcrun xcresulttool get test-results summary --path $results)." >&2
    exit 1
  fi
fi
if [ "$status" -ne 0 ]; then
  exit "$status"
fi

# Any warning fails the run, as in `scripts/desktop/test.sh`.
if [ -f "$logs_dir/ios-test.toon" ]; then
  warning_count=$(awk '/^ *warnings: [0-9]+/ { print $2; exit }' "$logs_dir/ios-test.toon")
  if [ "${warning_count:-0}" -gt 0 ]; then
    echo "Tests emitted warnings; fix them (see warnings[] above)." >&2
    exit 1
  fi
fi
