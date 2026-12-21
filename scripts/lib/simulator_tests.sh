# Runs an app's tests on its simulators. Set these before calling `run_simulator_tests`:
#   tests_name       the prefix of the logs, failures folder, and summary
#   tests_scheme     the scheme whose test action runs `tests_target`
#   tests_target     the test target, which filters are under
#   tests_platform   the simulator platform a build for testing targets
#   tests_devices    the simulators to test on by default
#   tests_simulator  the function printing a simulator's UDID from its name and `test`

run_simulator_tests() {
  local device_names
  device_names=$(IFS='|'; echo "${tests_devices[*]}")
  usage() {
    echo "usage: $0 [--no-xcsift] [--build-only | --without-building] [--device $device_names] [filter ...]"
  }

  # Each filter is an `-only-testing` identifier under the test target, such as `SnapshotTests` or
  # `SnapshotTests/workspaceFiles()`.
  only_testing=()
  mode=all
  devices=("${tests_devices[@]}")
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-xcsift)
        use_xcsift=false
        ;;
      --build-only)
        mode=build
        ;;
      --without-building)
        mode=prebuilt
        ;;
      --device)
        [ $# -ge 2 ] || { usage >&2; exit 1; }
        devices=("$2")
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      -*)
        usage >&2
        exit 1
        ;;
      *)
        only_testing+=("-only-testing:${tests_target}/$1")
        ;;
    esac
    shift
  done

  products="$ios_derived_data/Build/Products"
  if [ "$mode" = build ]; then
    generate_ios_project
    # A test run on another machine finds what this builds by its `.xctestrun`, so leave no stale one beside it. Each
    # scheme's has its name first, and both share the products folder.
    rm -f "$products/${tests_scheme}_"*.xctestrun
    run_filtered "$tests_name-build-for-testing" xcodebuild build-for-testing -project "$ios_project" -scheme "$tests_scheme" \
      -destination "generic/platform=$tests_platform" -derivedDataPath "$ios_derived_data" "${ios_build_settings[@]}"
    if grep -Eq '^ *warnings: [1-9]' "$logs_dir/$tests_name-build-for-testing.toon" 2>/dev/null; then
      echo "The build emitted warnings; fix them (see warnings[] above)." >&2
      exit 1
    fi
    echo "Built $tests_scheme's tests for the $tests_platform."
    exit 0
  elif [ "$mode" = prebuilt ]; then
    xctestruns=("$products/${tests_scheme}_"*.xctestrun)
    if [ ! -f "${xctestruns[0]}" ] || [ ${#xctestruns[@]} -ne 1 ]; then
      echo "error: expected one ${tests_scheme}_*.xctestrun in $products; build with --build-only first." >&2
      exit 1
    fi
  else
    generate_ios_project
  fi

  # In CI, a booting simulator's services can exhaust the runner's memory and slow everything to a crawl, which no other
  # log shows, so sample its load and top processes into a log the workflow uploads.
  if [ "${CI:-false}" = true ]; then
    mkdir -p "$logs_dir"
    resources_log="$logs_dir/$tests_name-resources.log"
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

  udids=()
  destinations=()
  for device in "${devices[@]}"; do
    udid=$("$tests_simulator" "$device" test)
    udids+=("$udid")
    destinations+=(-destination "id=$udid")
  done
  # One at a time, fully up before xcodebuild launches the runner: CI lost the runner ("Lost pending connection to the test
  # runner before launch") when xcodebuild booted both fresh simulators at once.
  mkdir -p "$logs_dir"
  boot_log="$logs_dir/$tests_name-boot.log"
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

  for udid in "${udids[@]}"; do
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
  export TEST_RUNNER_SNAPSHOT_ARTIFACTS="${SNAPSHOT_ARTIFACTS:-$repo_root/.build/$tests_name-snapshot-failures}"
  export TEST_RUNNER_RECORD_SNAPSHOTS="${RECORD_SNAPSHOTS:-}"
  mkdir -p "$TEST_RUNNER_SNAPSHOT_ARTIFACTS"

  results="$logs_dir/$tests_name-test.xcresult"
  rm -rf "$results"
  status=0
  if [ "$mode" = prebuilt ]; then
    run_filtered "$tests_name-test" xcodebuild test-without-building -xctestrun "${xctestruns[0]}" "${destinations[@]}" \
      -resultBundlePath "$results" ${only_testing[@]+"${only_testing[@]}"} || status=$?
  else
    run_filtered "$tests_name-test" xcodebuild test -project "$ios_project" -scheme "$tests_scheme" "${destinations[@]}" \
      -derivedDataPath "$ios_derived_data" "${ios_build_settings[@]}" -resultBundlePath "$results" ${only_testing[@]+"${only_testing[@]}"} || status=$?
  fi

  # In CI, a simulator left booted can keep saturating the runner after its tests and stall the checks below to the step
  # timeout (actions/runner-images#15553).
  if [ "${CI:-false}" = true ]; then
    for udid in "${udids[@]}"; do
      with_deadline 120 xcrun simctl shutdown "$udid" || true
    done
  fi

  # The result bundle counts what xcsift doesn't: a run with no tests or a skipped one, which would otherwise pass quietly,
  # and SwiftUI's runtime issues.
  if [ -d "$results" ]; then
    summary=$(xcrun xcresulttool get test-results summary --path "$results" --compact)
    read -r total skipped runtime_issues < <(python3 -I -c '
import json, sys
summary = json.loads(sys.argv[1])
print(summary.get("totalTestCount", 0), summary.get("skippedTests", 0), len(summary.get("runtimeWarnings", [])))
' "$summary")
    echo "${tests_name}_tests: $total, each on ${#udids[@]} simulator(s); $skipped skipped, $runtime_issues runtime issues"
    if [ "$status" -eq 0 ] && [ "$total" -eq 0 ]; then
      echo "No tests ran; check the filters." >&2
      exit 1
    fi
    if [ "$status" -eq 0 ] && [ "$skipped" -gt 0 ]; then
      echo "Tests were skipped; every test runs on every simulator (see $results)." >&2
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
  if [ -f "$logs_dir/$tests_name-test.toon" ]; then
    warning_count=$(awk '/^ *warnings: [0-9]+/ { print $2; exit }' "$logs_dir/$tests_name-test.toon")
    if [ "${warning_count:-0}" -gt 0 ]; then
      echo "Tests emitted warnings; fix them (see warnings[] above)." >&2
      exit 1
    fi
  fi
}

# Records or verifies an app's snapshot baselines through `$1`, its `test.sh`, with `tests_name` set as for
# `run_simulator_tests`.
run_simulator_snapshots() {
  local test_script=$1
  shift
  usage() {
    cat <<USAGE
Usage: $0 [--no-xcsift] <verify|record> [filter ...]

Defaults to the whole \`SnapshotTests\` suite when no filter is given; filters are \`test.sh\`'s.

Examples:
  $0 verify
  $0 record "SnapshotTests/<test>()"
USAGE
  }

  passthrough=()
  if [ "${1:-}" = --no-xcsift ]; then
    passthrough+=(--no-xcsift)
    shift
  fi

  if [ "$#" -lt 1 ]; then
    usage >&2
    exit 1
  fi
  mode=$1
  shift
  case "$mode" in
    verify|record)
      ;;
    *)
      usage >&2
      exit 1
      ;;
  esac

  if [ "$#" -eq 0 ]; then
    set -- SnapshotTests
  fi

  # Its own folder: wiping `test.sh`'s would erase a full run's failures before they're read.
  export SNAPSHOT_ARTIFACTS="$repo_root/.build/$tests_name-snapshot-verify-failures"
  rm -rf "$SNAPSHOT_ARTIFACTS"

  if [ "$mode" = record ]; then
    # Recording fails every test it records, by design, so the status says nothing about the baselines; the verify pass
    # below is the judge.
    set +e
    RECORD_SNAPSHOTS=1 "$test_script" ${passthrough[@]+"${passthrough[@]}"} "$@"
    record_status=$?
    set -e
    if [ "$record_status" -ne 0 ]; then
      echo "Snapshot record run exited $record_status; verifying the recorded references..."
    fi
  fi

  "$test_script" ${passthrough[@]+"${passthrough[@]}"} "$@"
  if [ "$mode" = record ]; then
    echo "Snapshots recorded and verified."
  else
    echo "Snapshot verification passed."
  fi
}
