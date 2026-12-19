#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"
source "$repo_root/scripts/lib/demo.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/ios/screenshots.sh [--no-xcsift] [-o|--output <dir>] [iphone|ipad ...] [scene ...]

Builds the debug app, then captures each demo scene (${demo_scenes[*]}), or only those named, on the tests' iPhone
and iPad simulators, or only those named, in light and dark, as <dir>/<scene>-<iphone|ipad>-<theme>.png,
.build/screenshots/ios by default. Each is the screen alone, its corners transparent, with the status bar showing 9:41
on January 9, and full signal and battery.

Each capture launches the copy run.sh --demo installs, "Markneat", over throwaway storage, so the dev build and its data
are left as they were. A simulator the run boots, it shuts down again, and the status bar goes back to the real one as
the run ends.
USAGE
}

output_dir="$repo_root/.build/screenshots/ios"
devices=()
scenes=()
while [ $# -gt 0 ]; do
  case "$1" in
    --no-xcsift)
      use_xcsift=false
      shift
      ;;
    -o|--output)
      if [ $# -lt 2 ]; then
        echo "error: $1 needs a value" >&2
        exit 1
      fi
      # common.sh moved to the repo root; a relative path means the caller's folder, which `cd` left in OLDPWD.
      case "$2" in
        /*) output_dir=$2 ;;
        *) output_dir="$OLDPWD/$2" ;;
      esac
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    iphone|ipad)
      devices+=("$1")
      shift
      ;;
    *)
      if ! is_demo_scene "$1"; then
        echo "error: unknown argument: $1 (a device, iphone or ipad, or a scene: ${demo_scenes[*]})" >&2
        exit 1
      fi
      scenes+=("$1")
      shift
      ;;
  esac
done
if [ ${#devices[@]} -eq 0 ]; then
  devices=(iphone ipad)
fi
if [ ${#scenes[@]} -eq 0 ]; then
  scenes=("${demo_scenes[@]}")
fi
xcsift_flags+=(-q)

work_dir="$repo_root/.build/ios-screenshot-work"
# What the run changed, so the cleanup puts back only that: simulators it overrode the status bar of, and booted.
overridden=()
booted=()
cleanup() {
  local udid
  for udid in ${overridden[@]+"${overridden[@]}"}; do
    xcrun simctl status_bar "$udid" clear >/dev/null 2>&1 || true
  done
  for udid in ${booted[@]+"${booted[@]}"}; do
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  done
  rm -rf "$work_dir"
}
trap cleanup EXIT

rm -rf "$work_dir"
mkdir -p "$work_dir" "$output_dir"
xcrun swiftc -O "$repo_root/scripts/lib/screenshot-diff.swift" -o "$work_dir/screenshot-diff"

udids=()
for device in "${devices[@]}"; do
  # The tests' simulators, on one iOS version, so captures change only with the app.
  udids+=("$(ios_simulator "$device" test)")
done

generate_ios_project
# Both simulators run the one build, made for the first.
run_filtered ios-screenshots-build xcodebuild build -project "$ios_project" -scheme "$ios_scheme" -configuration Debug \
  -derivedDataPath "$ios_derived_data" -destination "id=${udids[0]}" "${ios_build_settings[@]}"

# 9:41 on January 9, as Apple shows its devices. A date makes the iPad show it rather than today's; given with this Mac's
# offset on that day, it reads 9:41 in the simulator's time zone, which is this Mac's. simctl takes only ISO 8601 with
# fractional seconds, and the iPad names the wrong weekday whatever the year.
status_time=$(python3 -I -c 'import datetime; print(datetime.datetime(2024, 1, 9, 9, 41).astimezone().isoformat(timespec="milliseconds"))')

is_booted() {
  xcrun simctl list devices --json | python3 -I -c '
import json, sys
devices = [d for runtime in json.load(sys.stdin)["devices"].values() for d in runtime]
sys.exit(0 if any(d["udid"] == sys.argv[1] and d["state"] == "Booted" for d in devices) else 1)
' "$1"
}

# Captures simulator `$1`'s screen to `$2` once the app, process `$3`, is in front, which it says by writing
# `$4`, and stops changing the screen: two captures a second apart that match pixel for pixel. Gives up after 30
# seconds, or when the app has quit, so neither a crash nor the home screen ever passes for a scene.
capture_settled() {
  local udid=$1 destination=$2 pid=$3 shown=$4
  local previous="$work_dir/previous.png" current="$work_dir/current.png" attempt
  rm -f "$previous"
  for attempt in $(seq 1 30); do
    sleep 1
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "error: the app quit before its capture; see the simulator's crash logs" >&2
      return 1
    fi
    if [ ! -f "$shown" ]; then
      continue
    fi
    if ! xcrun simctl io "$udid" screenshot --type=png --mask=alpha "$current" >"$work_dir/io.log" 2>&1; then
      cat "$work_dir/io.log" >&2
      return 1
    fi
    if [ -f "$previous" ] && [ "$("$work_dir/screenshot-diff" "$previous" "$current")" = same ]; then
      mv "$current" "$destination"
      return 0
    fi
    mv "$current" "$previous"
  done
  if [ ! -f "$shown" ]; then
    echo "error: the app never came to the front" >&2
  else
    echo "error: the screen never settled" >&2
  fi
  return 1
}

for index in "${!devices[@]}"; do
  device=${devices[$index]}
  udid=${udids[$index]}
  if ! is_booted "$udid"; then
    xcrun simctl boot "$udid"
    booted+=("$udid")
  fi
  xcrun simctl bootstatus "$udid" >/dev/null
  install_ios_demo_app "$udid"
  # The app writes it in `AppStorageProfile.demo()`'s folder, which each launch wipes, once it's in front.
  shown="$(xcrun simctl get_app_container "$udid" "$demo_bundle_id" data)/tmp/MarkneatDemo/shown"
  overridden+=("$udid")
  xcrun simctl status_bar "$udid" override --time "$status_time" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
  for scene in "${scenes[@]}"; do
    # Both themes are captured before either replaces the last good pair, so a scene's two captures always match.
    for theme in light dark; do
      xcrun simctl terminate "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
      # Gone before the launch, so only this launch's marker counts.
      rm -f "$shown"
      launched=$(xcrun simctl launch "$udid" "$demo_bundle_id" -DemoScene "$scene" -DemoTheme "$theme")
      capture_settled "$udid" "$work_dir/settled-$theme.png" "${launched##*: }" "$shown"
    done
    for theme in light dark; do
      destination="$output_dir/$scene-$device-$theme.png"
      mv "$work_dir/settled-$theme.png" "$destination"
      echo "Saved $destination"
    done
  done
  xcrun simctl terminate "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
done
